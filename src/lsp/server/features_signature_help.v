module server

import lsp
import core.psi
import core.loglib

pub fn (mut ls LanguageServer) signature_help(params lsp.SignatureHelpParams) ?lsp.SignatureHelp {
	uri := params.text_document.uri.normalize()
	file := ls.get_file(uri)?

	offset := file.find_offset(params.position)
	element := file.psi_file.find_element_at(offset) or {
		loglib.with_fields({
			'offset': offset.str()
		}).warn('Cannot find element')
		return none
	}

	// --- Function / method call signature help ---
	if call := element.parent_of_type_or_self(.call_expression) {
		if call is psi.CallExpression {
			resolved := call.resolve() or {
				loglib.with_fields({
					'offset': offset.str()
				}).warn('Cannot resolve call expression for signature help')
				return none
			}

			if resolved is psi.FunctionOrMethodDeclaration {
				ctx := params.context
				active_parameter := call.parameter_index_on_offset(offset)

				if ctx.is_retrigger {
					mut help := ctx.active_signature_help
					help.active_parameter = active_parameter
					return help
				}

				signature := resolved.signature()?
				parameters := signature.parameters()

				mut param_infos := []lsp.ParameterInformation{}
				for parameter in parameters {
					param_infos << lsp.ParameterInformation{
						label: parameter.get_text()
					}
				}

				return lsp.SignatureHelp{
					active_parameter: active_parameter
					signatures:       [
						lsp.SignatureInformation{
							label:      'fn ${resolved.name()}${signature.get_text()}'
							parameters: param_infos
						},
					]
				}
			}
		}
	}

	// --- Struct literal signature help ---
	// Triggered when the cursor is inside a type_initializer_body (the `{ ... }`
	// part of `StructName{ field: value }`).  We walk up to the type_initializer
	// node, infer its type, look up the struct declaration, and return a
	// SignatureHelp listing every field that has not yet been assigned.
	if type_init := element.parent_of_type_or_self(.type_initializer) {
		if type_init is psi.TypeInitializer {
			// Infer the concrete type of this initializer expression.
			ti_type := type_init.get_type()
			struct_name := ti_type.name()
			if struct_name == '' || struct_name == 'unknown' {
				return none
			}

			// Resolve the struct via the package-level helper (searches all index
			// locations: workspace, stdlib, modules).
			// find_struct takes a fully-qualified name; try the plain name first,
			// then prefixed with the module from the type string if available.
			mut sd := psi.find_struct(struct_name) or {
				fqn := ti_type.qualified_name()
				psi.find_struct(fqn) or {
					loglib.with_fields({
						'struct': struct_name
					}).warn('Cannot resolve struct for signature help')
					return none
				}
			}

			// Collect field names already present in the literal so we can
			// exclude them from the "remaining fields" hint.
			// Walk the type_initializer_body for keyed_element nodes.
			mut filled := map[string]bool{}
			fallback_body := psi.PsiElement(type_init.PsiElementImpl)
			body := type_init.find_child_by_name('body') or { fallback_body }
			for ke in body.find_children_by_type(.keyed_element) {
				if ke is psi.KeyedElement {
					if fn_node := ke.field() {
						if ref := fn_node.reference_expression() {
							key := ref.name()
							if key != '' {
								filled[key] = true
							}
						}
					}
				}
			}

			// Build one ParameterInformation per remaining (unfilled) field.
			mut param_infos := []lsp.ParameterInformation{}
			mut active_parameter := 0
			mut param_idx := 0
			for field_elem in sd.fields() {
				if field_elem is psi.FieldDeclaration {
					field_name := field_elem.name()
					if field_name == '' || filled[field_name] {
						continue
					}
					field_type_str := field_elem.get_type().readable_name()
					param_infos << lsp.ParameterInformation{
						label: '${field_name}: ${field_type_str}'
					}
					// Highlight the field under the cursor as the active parameter.
					if ref_elem := element.parent_of_type_or_self(.reference_expression) {
						if ref_elem.get_text() == field_name {
							active_parameter = param_idx
						}
					}
					param_idx++
				}
			}

			if param_infos.len == 0 {
				return none
			}

			sig_label := '${struct_name}{ ${param_infos.map(it.label).join(', ')} }'

			return lsp.SignatureHelp{
				active_parameter: active_parameter
				signatures:       [
					lsp.SignatureInformation{
						label:      sig_label
						parameters: param_infos
					},
				]
			}
		}
	}

	return none
}
