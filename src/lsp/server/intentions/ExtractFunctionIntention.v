module intentions

import lsp
import strings
import core.psi
import core.psi.types
import lsp.server.tform
import lsp.server.file_diff

// ExtractFunctionIntention wraps the selected statement(s) into a new top-level
// `fn` placed directly after the enclosing function declaration.
//
// Trigger: place the cursor on any statement inside a function body (or make a
// multi-line selection spanning several statements), then invoke the code-action
// light-bulb (Alt+Enter / Cmd+. depending on editor).
//
// What it does:
//   1. Finds the `simple_statement` nodes covered by the cursor/selection.
//   2. Collects variables read from outer scope → parameters.
//   3. Collects variables written inside and used after → return values.
//   4. Replaces the selected lines with a call to the new function.
//   5. Appends the new function definition after the enclosing function.
pub struct ExtractFunctionIntention {
pub:
	id   string = 'velvet.extractFunction'
	name string = 'Extract function'
}

fn (_ &ExtractFunctionIntention) is_available(ctx IntentionContext) bool {
	pos := tform.lsp_position_to_position(ctx.position)
	element := ctx.containing_file.find_element_at_pos(pos) or { return false }
	// Must be inside a function body — not at top-level.
	_ = element.parent_of_any_type(.function_declaration, .function_literal) or { return false }
	// Must be on or inside a statement.
	_ = find_enclosing_statement(element) or { return false }
	return true
}

fn (_ &ExtractFunctionIntention) invoke(ctx IntentionContext) ?lsp.WorkspaceEdit {
	source := ctx.containing_file.text()
	lines := source.split_into_lines()

	start_line := ctx.range.start.line
	end_line := if ctx.range.end.line > start_line { ctx.range.end.line } else { start_line }

	pos := tform.lsp_position_to_position(ctx.position)
	element := ctx.containing_file.find_element_at_pos(pos)?
	enclosing_fn := element.parent_of_any_type(.function_declaration, .function_literal)?

	selected_stmts := collect_statements_in_range(enclosing_fn, start_line, end_line)
	if selected_stmts.len == 0 {
		return none
	}

	actual_start := selected_stmts.first().text_range().line
	actual_end := selected_stmts.last().text_range().end_line

	params := collect_outer_reads(selected_stmts, enclosing_fn)
	returns := collect_outer_writes(selected_stmts, enclosing_fn, actual_end)

	new_fn_name := unique_fn_name('extracted', source)
	indent := leading_whitespace(source, actual_start)

	param_def_parts := params.map(fn (p ExtractedParam) string {
		if p.type_text == '' {
			return '${p.name} /* T */'
		}
		return '${p.name} ${p.type_text}'
	})
	param_call_parts := params.map(fn (p ExtractedParam) string { return p.name })

	return_annotation := match returns.len {
		0 { '' }
		1 { ' ${returns[0].type_text}' }
		else {
			mut sb := strings.new_builder(64)
			sb.write_string(' (')
			for i, r in returns {
				if i > 0 { sb.write_string(', ') }
				sb.write_string(r.type_text)
			}
			sb.write_string(')')
			sb.str()
		}
	}

	mut new_body_sb := strings.new_builder(256)
	for l := actual_start; l <= actual_end && l < lines.len; l++ {
		stripped := strip_one_indent_level(lines[l], indent)
		new_body_sb.write_string('\t')
		new_body_sb.write_string(stripped)
		new_body_sb.write_string('\n')
	}
	if returns.len == 1 {
		new_body_sb.write_string('\treturn ${returns[0].name}\n')
	} else if returns.len > 1 {
		new_body_sb.write_string('\treturn ${returns.map(it.name).join(', ')}\n')
	}
	new_body := new_body_sb.str()

	fn_sig := 'fn ${new_fn_name}(${param_def_parts.join(', ')})${return_annotation} {'
	new_fn_text := '${fn_sig}\n${new_body}}'

	call_expr := '${new_fn_name}(${param_call_parts.join(', ')})'
	call_line := if returns.len == 1 {
		'${indent}${returns[0].name} := ${call_expr}'
	} else if returns.len > 1 {
		'${indent}${returns.map(it.name).join(', ')} := ${call_expr}'
	} else {
		'${indent}${call_expr}'
	}

	uri := ctx.containing_file.uri()
	mut diff := file_diff.Diff.for_file(uri)

	diff.replace_range(
		lsp.Range{
			start: lsp.Position{ line: actual_start, character: 0 }
			end:   lsp.Position{ line: actual_end + 1, character: 0 }
		},
		'${call_line}\n',
	)

	fn_end_line := enclosing_fn.text_range().end_line
	diff.append_as_next_line(fn_end_line, '\n${new_fn_text}')

	return diff.to_workspace_edit()
}

// ---------------------------------------------------------------------------
// Data types
// ---------------------------------------------------------------------------

struct ExtractedParam {
	name      string
	type_text string
}

// ---------------------------------------------------------------------------
// Statement collection
// ---------------------------------------------------------------------------

fn find_enclosing_statement(element psi.PsiElement) ?psi.PsiElement {
	mut cursor := element
	for {
		parent := cursor.parent() or { return none }
		et := parent.element_type()
		if et == .block {
			return cursor
		}
		if et in [.source_file, .function_declaration, .function_literal] {
			return none
		}
		cursor = parent
	}
	return none
}

fn collect_statements_in_range(enclosing_fn psi.PsiElement, start_line int, end_line int) []psi.PsiElement {
	block := find_fn_block(enclosing_fn) or { return [] }
	stmts := block.find_children_by_type(.simple_statement)
	mut result := []psi.PsiElement{}
	for stmt in stmts {
		r := stmt.text_range()
		if r.line >= start_line && r.line <= end_line {
			result << stmt
		}
	}
	return result
}

fn find_fn_block(fn_el psi.PsiElement) ?psi.PsiElement {
	for child in fn_el.children() {
		if child.element_type() == .block {
			return child
		}
	}
	return none
}

// ---------------------------------------------------------------------------
// Variable analysis
// ---------------------------------------------------------------------------

fn collect_outer_reads(stmts []psi.PsiElement, enclosing_fn psi.PsiElement) []ExtractedParam {
	if stmts.len == 0 { return [] }
	first_line := stmts[0].text_range().line

	// Collect all names declared inside the selection.
	mut declared_inside := map[string]bool{}
	for stmt in stmts {
		psi.inspect(stmt, fn [mut declared_inside] (el psi.PsiElement) bool {
			if el is psi.VarDefinition {
				name := el.name()
				if name != '' && name != '_' {
					declared_inside[name] = true
				}
			}
			return true
		})
	}

	mut seen := map[string]bool{}
	mut result := []ExtractedParam{}

	for stmt in stmts {
		psi.inspect(stmt, fn [mut seen, mut result, first_line, declared_inside] (el psi.PsiElement) bool {
			if el !is psi.ReferenceExpression {
				return true
			}
			ref := el as psi.ReferenceExpression
			name := ref.name()
			if name == '' || name == '_' || name in seen || name in declared_inside {
				return true
			}
			resolved := ref.resolve() or { return true }
			match resolved {
				psi.VarDefinition {
					if resolved.text_range().line < first_line {
						seen[name] = true
						result << ExtractedParam{ name: name, type_text: type_text_of(resolved) }
					}
				}
				psi.ParameterDeclaration {
					seen[name] = true
					result << ExtractedParam{ name: name, type_text: type_text_of(resolved) }
				}
				else {}
			}
			return true
		})
	}

	return result
}

fn collect_outer_writes(stmts []psi.PsiElement, enclosing_fn psi.PsiElement, last_stmt_line int) []ExtractedParam {
	mut defined := map[string]psi.PsiElement{}
	for stmt in stmts {
		psi.inspect(stmt, fn [mut defined] (el psi.PsiElement) bool {
			if el is psi.VarDefinition {
				name := el.name()
				if name != '' && name != '_' {
					defined[name] = el
				}
			}
			return true
		})
	}
	if defined.len == 0 { return [] }

	block := find_fn_block(enclosing_fn) or { return [] }
	mut used_after := map[string]bool{}
	psi.inspect(block, fn [mut used_after, defined, last_stmt_line] (el psi.PsiElement) bool {
		if el !is psi.ReferenceExpression {
			return true
		}
		ref := el as psi.ReferenceExpression
		name := ref.name()
		if name !in defined { return true }
		if el.text_range().line > last_stmt_line {
			used_after[name] = true
		}
		return true
	})

	mut result := []ExtractedParam{}
	for name, def_node in defined {
		if name in used_after {
			result << ExtractedParam{ name: name, type_text: type_text_of(def_node) }
		}
	}
	return result
}

fn type_text_of(element psi.PsiElement) string {
	typ := psi.infer_type(element)
	if typ is types.UnknownType {
		return ''
	}
	name := typ.readable_name()
	if name == 'unknown' || name == '' {
		return ''
	}
	return name
}

// ---------------------------------------------------------------------------
// Naming helpers
// ---------------------------------------------------------------------------

fn unique_fn_name(base string, source string) string {
	if !source_contains_word(source, base) {
		return base
	}
	for i := 2; ; i++ {
		candidate := '${base}${i}'
		if !source_contains_word(source, candidate) {
			return candidate
		}
	}
	return base
}

// ---------------------------------------------------------------------------
// Indentation helpers
// ---------------------------------------------------------------------------

// strip_one_indent_level removes one leading tab (or a group of spaces
// equivalent to one tab level) from `line`, relative to `base_indent`.
fn strip_one_indent_level(line string, base_indent string) string {
	prefix_tab := base_indent + '\t'
	if line.starts_with(prefix_tab) {
		return line[prefix_tab.len..]
	}
	prefix_4 := base_indent + '    '
	if line.starts_with(prefix_4) {
		return line[prefix_4.len..]
	}
	// If the line is the base indent itself, return empty.
	if line == base_indent {
		return ''
	}
	// Fallback: strip one tab if present.
	if line.len > 0 && line[0] == `\t` {
		return line[1..]
	}
	return line
}
