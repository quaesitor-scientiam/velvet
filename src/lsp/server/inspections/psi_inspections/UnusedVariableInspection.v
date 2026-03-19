module psi_inspections

import core.psi
import lsp.server.inspections

// UnusedVariableInspection warns when a local variable declared with `:=` is
// never referenced after its declaration.
//
// Variables whose names start with `_` (the V convention for intentionally
// unused values) are silently ignored.  Variables declared inside `test_*`
// functions are also ignored to match the behaviour of UnusedParameterInspection.
//
// Algorithm: for every VarDefinition found in the file, scan all
// ReferenceExpression nodes that appear *after* the declaration's position
// inside the same enclosing block. If none resolve to the variable name,
// report a warning on the identifier range.
pub struct UnusedVariableInspection {}

pub fn (mut _ UnusedVariableInspection) process(psi_file &psi.PsiFile) []inspections.Report {
	mut reports := []inspections.Report{}

	mut walker := psi.new_tree_walker(psi_file.root().node())
	defer { walker.free() }

	for {
		ast_node := walker.next() or { break }
		if ast_node.type_name != .var_declaration {
			continue
		}
		decl_elem := psi.create_element(ast_node, psi_file)
		if decl_elem !is psi.VarDeclaration {
			continue
		}
		if decl_elem is psi.VarDeclaration {
			// Skip variables inside test functions.
			if fn_decl := decl_elem.parent_of_type(.function_declaration) {
				if fn_decl is psi.FunctionOrMethodDeclaration {
					if fn_decl.name().starts_with('test_') {
						continue
					}
				}
			}

			// Find the enclosing block so we can restrict the search scope.
			enclosing_block := decl_elem.parent_of_type(.block) or { continue }
			decl_range := decl_elem.text_range()

			for raw_var in decl_elem.vars() {
				if raw_var is psi.VarDefinition {
					name := raw_var.name()
					if name == '' || name == '_' || name.starts_with('_') {
						continue
					}

					mut used := false
					mut body_walker := psi.new_tree_walker(enclosing_block.node())
					for {
						inner_node := body_walker.next() or { break }
						if inner_node.type_name != .reference_expression {
							continue
						}
						inner_elem := psi.create_element(inner_node, psi_file)
						if inner_elem is psi.ReferenceExpression {
							// Only consider references that come *after* the declaration.
							ref_range := inner_elem.text_range()
							if ref_range.line < decl_range.line {
								continue
							}
							if ref_range.line == decl_range.line
								&& ref_range.column <= decl_range.column {
								continue
							}
							// Skip qualified references (e.g. foo.bar — `bar` is not our var).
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
							code:    'unused_variable'
							message: "unused variable '${name}'"
							range:   raw_var.identifier_text_range()
						}
					}
				}
			}
		}
	}

	return reports
}
