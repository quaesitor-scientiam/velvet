module psi_inspections

import core.psi
import lsp.server.inspections

// DeadCodeInspection detects statements that can never be reached because they
// follow an unconditional transfer-of-control statement in the same block.
//
// Transfer-of-control statements recognised:
//   - return
//   - break
//   - continue
//   - goto
//   - A call expression whose callee is `panic`, `exit`, `os.exit`, or `os.panic`
//
// Unreachable statements are tagged with code `unreachable_code` and kind
// `.notice` so that `diagnostics.v` maps them to the `DiagnosticTag.unnecessary`
// LSP tag, which most editors render as greyed-out text.
pub struct DeadCodeInspection {}

pub fn (mut _ DeadCodeInspection) process(psi_file &psi.PsiFile) []inspections.Report {
	mut reports := []inspections.Report{}

	mut walker := psi.new_tree_walker(psi_file.root().node())
	defer { walker.free() }

	for {
		ast_node := walker.next() or { break }
		if ast_node.type_name != .block {
			continue
		}
		block_elem := psi.create_element(ast_node, psi_file)

		// Iterate the direct named children of the block (skips punctuation
		// tokens such as `{` and `}` that tree-sitter includes as unnamed nodes).
		children := block_elem.named_children()
		mut terminator_line := -1

		for child in children {
			if terminator_line >= 0 {
				// Everything after the terminator is unreachable.
				range := child.text_range()
				// Skip synthetic/empty nodes that have no source position.
				if range.line == 0 && range.column == 0 && range.end_line == 0
					&& range.end_column == 0 {
					continue
				}
				reports << inspections.Report{
					kind:    .notice
					code:    'unreachable_code'
					message: 'unreachable code'
					range:   range
				}
				continue
			}

			if is_terminator(child, psi_file) {
				terminator_line = child.text_range().line
			}
		}
	}

	return reports
}

// is_terminator returns true when `element` is a statement that always transfers
// control out of the current block.
fn is_terminator(element psi.PsiElement, psi_file &psi.PsiFile) bool {
	et := element.element_type()

	// Direct transfer-of-control statements.
	if et in [.return_statement, .break_statement, .continue_statement, .goto_statement] {
		return true
	}

	// Simple statements wrapping one of the above (the grammar wraps most
	// statements in a `simple_statement` node).
	if et == .simple_statement {
		first := element.first_child() or { return false }
		return is_terminator(first, psi_file)
	}

	// Call expressions to known noreturn functions.
	if element is psi.CallExpression {
		return is_noreturn_call(element, psi_file)
	}

	return false
}

// noreturn_names is the set of function names (unqualified and qualified) that
// are known to never return.
const noreturn_names = ['panic', 'exit', 'os.exit', 'os.panic', 'os.exit', 'error']

fn is_noreturn_call(call psi.CallExpression, psi_file &psi.PsiFile) bool {
	// Build the callee text from the call expression's first child.
	callee_text := if sel := call.find_child_by_type(.selector_expression) {
		sel.get_text()
	} else if ref := call.find_child_by_type(.reference_expression) {
		ref.get_text()
	} else {
		''
	}
	return callee_text in noreturn_names
}
