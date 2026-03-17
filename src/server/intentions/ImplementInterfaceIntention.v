module intentions

import lsp
import strings
import analyzer.psi
import analyzer.psi.search
import server.tform
import server.file_diff

// ImplementInterfaceIntention offers to generate stub method bodies for every
// interface that is defined in the workspace but not yet fully satisfied by the
// struct under the cursor.
//
// Trigger: place the cursor on (or inside) a struct name, then invoke the
// code-action light-bulb (Alt+Enter / Cmd+. depending on editor).
pub struct ImplementInterfaceIntention {
pub:
	id   string = 'velvet.implementInterface'
	name string = 'Implement interface'
}

fn (_ &ImplementInterfaceIntention) is_available(ctx IntentionContext) bool {
	pos := tform.lsp_position_to_position(ctx.position)
	declaration := find_declaration_at_pos(ctx.containing_file, pos) or { return false }
	if declaration is psi.StructDeclaration {
		return missing_interface_methods(declaration).len > 0
	}
	return false
}

fn (_ &ImplementInterfaceIntention) invoke(ctx IntentionContext) ?lsp.WorkspaceEdit {
	pos := tform.lsp_position_to_position(ctx.position)
	declaration := find_declaration_at_pos(ctx.containing_file, pos)?
	if declaration is psi.StructDeclaration {
		missing := missing_interface_methods(declaration)
		if missing.len == 0 {
			return none
		}

		uri := ctx.containing_file.uri()
		source := ctx.containing_file.text()
		lines := source.split_into_lines()
		// Insert stubs after the last line of the file.
		insert_line := lines.len - 1

		struct_name := declaration.name()
		// Conventional V receiver name: first letter of the struct name, lower-cased.
		receiver_name := struct_name[..1].to_lower()

		mut diff := file_diff.Diff.for_file(uri)
		for method in missing {
			stub := generate_method_stub(method, struct_name, receiver_name)
			diff.append_as_next_line(insert_line, stub)
		}
		return diff.to_workspace_edit()
	}
	return none
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

// missing_interface_methods returns the set of InterfaceMethodDeclaration
// elements that need to be added to `strukt` so that it satisfies at least one
// new interface visible in the workspace index.
//
// Strategy:
//  1. Find all interfaces in the workspace index.
//  2. Remove the ones already fully satisfied by the struct (via search.supers).
//  3. From the remaining not-yet-satisfied interfaces, collect every method
//     that the struct does not already implement.
fn missing_interface_methods(strukt psi.StructDeclaration) []psi.InterfaceMethodDeclaration {
	// Interfaces already satisfied – we can skip their methods entirely.
	satisfied := search.supers(strukt)
	mut satisfied_names := map[string]bool{}
	for el in satisfied {
		if el is psi.InterfaceDeclaration {
			satisfied_names[el.name()] = true
		}
	}

	// All interfaces recorded in the workspace index.
	// stubs_index is a __global declared in the psi package; it is accessible
	// bare (without any qualifier) from any V module, just like resolve_cache.
	all_ifaces := stubs_index.get_all_elements_from_by_key(.workspace, .interfaces)

	// Methods the struct already implements.
	struct_type := strukt.get_type()
	existing_methods := psi.methods_list(struct_type)
	mut existing_names := map[string]bool{}
	for m in existing_methods {
		if m is psi.FunctionOrMethodDeclaration {
			existing_names[m.name()] = true
		}
	}

	mut result := []psi.InterfaceMethodDeclaration{}
	// Avoid generating duplicate stubs when multiple interfaces share a method name.
	mut seen_methods := map[string]bool{}

	for iface_el in all_ifaces {
		if iface_el is psi.InterfaceDeclaration {
			// Skip interfaces the struct already fully satisfies.
			if iface_el.name() in satisfied_names {
				continue
			}

			for method_el in iface_el.methods() {
				if method_el is psi.InterfaceMethodDeclaration {
					method_name := method_el.name()
					if method_name in existing_names {
						continue
					}
					if method_name in seen_methods {
						continue
					}
					seen_methods[method_name] = true
					result << method_el
				}
			}
		}
	}

	return result
}

// generate_method_stub produces a V method stub for the given interface method.
//
// Example output for `speak(volume int) string`:
//   fn (m MyStruct) speak(volume int) string {
//   	// TODO: implement
//   }
fn generate_method_stub(method psi.InterfaceMethodDeclaration, struct_name string, receiver_name string) string {
	method_name := method.name()

	sig := method.signature() or {
		// No signature info – emit the simplest possible stub.
		return 'fn (${receiver_name} ${struct_name}) ${method_name}() {\n\t// TODO: implement\n}'
	}

	// Build parameter list from the stub/live signature.
	mut param_parts := []string{}
	for param_el in sig.parameters() {
		if param_el is psi.ParameterDeclaration {
			param_name := param_el.name()
			// get_text() on the plain_type child gives the exact source spelling,
			// which is what we want in the generated stub.
			type_text := param_type_text(param_el)
			if param_name == '' || type_text == '' {
				continue
			}
			mut sb := strings.new_builder(32)
			if param_el.is_mutable() {
				sb.write_string('mut ')
			}
			sb.write_string(param_name)
			sb.write_string(' ')
			sb.write_string(type_text)
			param_parts << sb.str()
		}
	}
	params_str := param_parts.join(', ')

	// Build return-type annotation (empty string when void).
	return_str := result_type_text(sig)

	return 'fn (${receiver_name} ${struct_name}) ${method_name}(${params_str})${return_str} {\n\t// TODO: implement\n}'
}

// param_type_text returns the source text of the type annotation for a parameter,
// e.g. "int", "string", "?MyStruct".
fn param_type_text(param psi.ParameterDeclaration) string {
	plain := param.find_child_by_type_or_stub(.plain_type) or { return '' }
	return plain.get_text()
}

// result_type_text returns " <type>" (with a leading space) if the signature has
// a return type, or an empty string for void functions.
fn result_type_text(sig psi.Signature) string {
	result_el := sig.result() or { return '' }
	text := result_el.get_text().trim_space()
	if text == '' {
		return ''
	}
	return ' ${text}'
}
