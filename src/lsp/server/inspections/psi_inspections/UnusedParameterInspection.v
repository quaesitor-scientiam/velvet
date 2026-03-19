module psi_inspections

import core.psi
import lsp.server.inspections

// UnusedParameterInspection warns when a function or method parameter is declared
// but never referenced inside the function body.
// Parameters whose names begin with `_` (the V convention for intentionally unused
// values) are silently ignored, as are all parameters in test functions.
pub struct UnusedParameterInspection {}

pub fn (mut _ UnusedParameterInspection) process(psi_file &psi.PsiFile) []inspections.Report {
	mut reports := []inspections.Report{}

	mut walker := psi.new_tree_walker(psi_file.root().node())
	defer { walker.free() }

	for {
		ast_node := walker.next() or { break }
		if ast_node.type_name != .function_declaration {
			continue
		}

		element := psi.create_element(ast_node, psi_file)
		if element !is psi.FunctionOrMethodDeclaration {
			continue
		}
		if element is psi.FunctionOrMethodDeclaration {
			if element.name().starts_with('test_') {
				continue
			}

			sig := element.signature() or { continue }
			body := element.find_child_by_type(.block) or { continue }

			for raw_param in sig.parameters() {
				if raw_param is psi.ParameterDeclaration {
					name := raw_param.name()
					if name == '' || name == '_' || name.starts_with('_') {
						continue
					}

					mut used := false
					mut body_walker := psi.new_tree_walker(body.node())
					for {
						inner_node := body_walker.next() or { break }
						if inner_node.type_name != .reference_expression {
							continue
						}
						inner_elem := psi.create_element(inner_node, psi_file)
						if inner_elem is psi.ReferenceExpression {
							// Skip qualified references (field accesses like foo.bar).
							if _ := inner_elem.qualifier() {
								continue
							}
							if inner_elem.name() == name {
								used = true
								break
							}
						}
					}
					unsafe { body_walker.free() }

					if !used {
						reports << inspections.Report{
							kind:    .warning
							code:    'unused_parameter'
							message: "unused parameter '${name}'"
							range:   raw_param.identifier_text_range()
						}
					}
				}
			}
		}
	}

	return reports
}
