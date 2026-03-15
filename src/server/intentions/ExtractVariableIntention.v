module intentions

import lsp
import strings
import analyzer.psi
import server.tform
import server.file_diff

// ExtractVariableIntention replaces the selected expression with a fresh variable
// declaration inserted on the line above the current statement.
//
// Trigger: place the cursor on (or select) any non-trivial expression, then invoke
// the code-action light-bulb (Alt+Enter / Cmd+. depending on editor).
pub struct ExtractVariableIntention {
pub:
	id   string = 'velvet.extractVariable'
	name string = 'Extract variable'
}

fn (_ &ExtractVariableIntention) is_available(ctx IntentionContext) bool {
	pos := tform.lsp_position_to_position(ctx.position)
	element := ctx.containing_file.find_element_at_pos(pos) or { return false }
	_ = find_extractable_expression(element) or { return false }
	return true
}

fn (_ &ExtractVariableIntention) invoke(ctx IntentionContext) ?lsp.WorkspaceEdit {
	pos := tform.lsp_position_to_position(ctx.position)
	element := ctx.containing_file.find_element_at_pos(pos)?
	expr := find_extractable_expression(element)?

	expr_text := expr.get_text()
	expr_range := expr.text_range()
	var_name := suggest_var_name(expr)
	source := ctx.containing_file.text()
	indent := leading_whitespace(source, expr_range.line)

	uri := ctx.containing_file.uri()
	mut diff := file_diff.Diff.for_file(uri)

	// Insert `<indent><var_name> := <expr>` as a new line before the current one.
	diff.append_as_prev_line(expr_range.line, '${indent}${var_name} := ${expr_text}')

	// Replace the original expression span with the variable name.
	diff.replace_range(
		lsp.Range{
			start: lsp.Position{ line: expr_range.line, character: expr_range.column }
			end:   lsp.Position{ line: expr_range.end_line, character: expr_range.end_column }
		},
		var_name,
	)

	return diff.to_workspace_edit()
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

// find_extractable_expression walks upward from `element` to find the nearest
// ancestor that is a compound expression worth extracting.
fn find_extractable_expression(element psi.PsiElement) ?psi.PsiElement {
	mut cursor := element

	for {
		is_extractable := cursor is psi.CallExpression
			|| cursor is psi.BinaryExpression
			|| cursor is psi.UnaryExpression
			|| cursor is psi.IndexExpression
			|| cursor is psi.SliceExpression
			|| cursor is psi.SelectorExpression
			|| cursor is psi.MapInitExpression
			|| cursor is psi.ArrayCreation
			|| cursor is psi.OrBlockExpression
			|| cursor is psi.OptionPropagationExpression
			|| cursor is psi.ResultPropagationExpression

		if is_extractable {
			return cursor
		}

		parent := cursor.parent() or { return none }

		// Stop at statement / declaration boundaries.
		et := parent.element_type()
		if et in [.simple_statement, .var_declaration, .assignment_statement, .source_file,
			.block, .function_declaration] {
			return none
		}

		cursor = parent
	}

	return none
}

// suggest_var_name derives a short variable name from the expression.
// Falls back to `extracted` when nothing useful can be inferred.
fn suggest_var_name(expr psi.PsiElement) string {
	if expr is psi.CallExpression {
		if sel := expr.find_child_by_type(.selector_expression) {
			if id := sel.find_child_by_type(.identifier) {
				raw := id.get_text()
				if raw.len > 0 {
					return snake_to_camel_lower(raw)
				}
			}
		}
		if id := expr.find_child_by_type(.identifier) {
			raw := id.get_text()
			if raw.len > 0 {
				return snake_to_camel_lower(raw)
			}
		}
	} else if expr is psi.SelectorExpression {
		if id := expr.find_last_child_by_type(.identifier) {
			raw := id.get_text()
			if raw.len > 0 {
				return snake_to_camel_lower(raw)
			}
		}
	}
	return 'extracted'
}

// snake_to_camel_lower converts `some_name` → `someName` for a nicer variable.
// Single-word identifiers are returned as-is.
fn snake_to_camel_lower(s string) string {
	parts := s.split('_').filter(it.len > 0)
	if parts.len <= 1 {
		return s
	}
	mut sb := strings.new_builder(s.len)
	sb.write_string(parts[0])
	for part in parts[1..] {
		if part.len == 0 {
			continue
		}
		sb.write_u8(part[0] - 32) // uppercase first letter (ASCII only)
		if part.len > 1 {
			sb.write_string(part[1..])
		}
	}
	return sb.str()
}
