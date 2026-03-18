module psi_inspections

import analyzer.psi
import analyzer.psi.search
import server.inspections

// InterfaceComplianceInspection surfaces – at edit time, without requiring a
// compiler run – situations where a struct has clearly started implementing an
// interface (it already provides at least one of the required methods) but is
// still missing one or more methods.
//
// Strategy:
//   1. Walk the AST of the open file and collect every struct_declaration node.
//   2. For each struct, ask search.supers() which interfaces it already fully
//      satisfies – skip those.
//   3. For every remaining workspace interface: if the struct implements at least
//      one of its methods (indicating intent), emit a warning listing the methods
//      that are still absent.
//
// This deliberately avoids false positives: structs that share method names by
// coincidence (zero intentional overlap) are ignored entirely.
pub struct InterfaceComplianceInspection {}

pub fn (mut _ InterfaceComplianceInspection) process(psi_file &psi.PsiFile) []inspections.Report {
	mut reports := []inspections.Report{}

	// All interfaces known to the workspace index.
	all_ifaces := stubs_index.get_all_elements_from_by_key(.workspace, .interfaces)
	if all_ifaces.len == 0 {
		return reports
	}

	// Walk the file's AST looking for struct declarations.
	mut walker := psi.new_tree_walker(psi_file.root().node())
	defer { walker.free() }

	for {
		ast_node := walker.next() or { break }
		if ast_node.type_name != .struct_declaration {
			continue
		}

		element := psi.create_element(ast_node, psi_file)
		if element !is psi.StructDeclaration {
			continue
		}
		if element is psi.StructDeclaration {
			// Methods the struct currently implements.
			struct_type := element.get_type()
			existing_methods := psi.methods_list(struct_type)
			if existing_methods.len == 0 {
				// A struct with no methods cannot be "mid-way" through implementing anything.
				continue
			}
			mut existing_names := map[string]bool{}
			for m in existing_methods {
				if m is psi.FunctionOrMethodDeclaration {
					existing_names[m.name()] = true
				}
			}

			// Interfaces the struct already fully satisfies – we can skip those.
			satisfied := search.supers(element)
			mut satisfied_names := map[string]bool{}
			for el in satisfied {
				if el is psi.InterfaceDeclaration {
					satisfied_names[el.name()] = true
				}
			}

			for iface_el in all_ifaces {
				if iface_el is psi.InterfaceDeclaration {
					if iface_el.name() in satisfied_names {
						continue
					}

					iface_methods := iface_el.methods()
					if iface_methods.len == 0 {
						continue
					}

					// Count how many of the interface's methods the struct already has.
					mut implemented_count := 0
					mut missing := []string{}
					for method_el in iface_methods {
						if method_el is psi.InterfaceMethodDeclaration {
							mname := method_el.name()
							if mname in existing_names {
								implemented_count++
							} else {
								missing << mname
							}
						}
					}

					// Only flag when the struct has at least one method from this
					// interface (showing intent) but is still missing others.
					if implemented_count == 0 || missing.len == 0 {
						continue
					}

					iface_name := iface_el.name()
					struct_name := element.name()
					missing_str := missing.join(', ')
					msg := 'struct `${struct_name}` partially implements `${iface_name}` but is missing: ${missing_str}'

					reports << inspections.Report{
						kind:     .warning
						code:     'interface_compliance'
						message:  msg
						filepath: psi_file.path
						source:   'velvet'
						range:    element.identifier_text_range()
					}
				}
			}
		}
	}

	return reports
}
