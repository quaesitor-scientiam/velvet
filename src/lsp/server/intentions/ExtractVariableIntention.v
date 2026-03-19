module intentions

import lsp
import strings
import core.psi
import lsp.server.tform
import lsp.server.file_diff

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
	base_name := suggest_var_name(expr)
	source := ctx.containing_file.text()
	indent := leading_whitespace(source, expr_range.line)
	var_name := unique_var_name(base_name, source)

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

// unique_var_name returns `base_name` if no variable with that name already exists
// in `source`.  Otherwise it appends incrementing integers (2, 3, …) until a name
// is found that does not appear as a whole word: `extracted`, `extracted2`, `extracted3`, …
fn unique_var_name(base_name string, source string) string {
	if !source_contains_word(source, base_name) {
		return base_name
	}
	for i := 2; ; i++ {
		candidate := '${base_name}${i}'
		if !source_contains_word(source, candidate) {
			return candidate
		}
	}
	return base_name // unreachable
}

// source_contains_word returns true when `word` appears as a standalone identifier
// (surrounded by non-word characters) anywhere in `source`.
// Uses a manual byte scan to avoid relying on `index_after` returning `?int`.
fn source_contains_word(source string, word string) bool {
	wlen := word.len
	slen := source.len
	if wlen == 0 || slen < wlen {
		return false
	}
	for i := 0; i <= slen - wlen; i++ {
		// Quick first-byte check before comparing the full word.
		if source[i] != word[0] {
			continue
		}
		// Compare all bytes of word against source[i..i+wlen].
		mut match_ := true
		for j := 1; j < wlen; j++ {
			if source[i + j] != word[j] {
				match_ = false
				break
			}
		}
		if !match_ {
			continue
		}
		// Whole-word boundary check.
		before_ok := i == 0 || !is_ident_char(source[i - 1])
		after_pos := i + wlen
		after_ok := after_pos >= slen || !is_ident_char(source[after_pos])
		if before_ok && after_ok {
			return true
		}
	}
	return false
}

fn is_ident_char(c u8) bool {
	return (c >= `a` && c <= `z`) || (c >= `A` && c <= `Z`) || (c >= `0` && c <= `9`) || c == `_`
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
