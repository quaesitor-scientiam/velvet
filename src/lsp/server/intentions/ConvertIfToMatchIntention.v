module intentions

import lsp
import strings
import core.psi
import lsp.server.tform
import lsp.server.file_diff

// ConvertIfToMatchIntention converts an if / else-if chain that compares a single
// subject expression with `==` into an idiomatic V `match` block.
//
// Every branch condition must be `<subject> == <value>` (or `<value> == <subject>`)
// with a textually identical subject across all branches.  A trailing `else` block
// is allowed and becomes the `else` arm of the generated `match`.
pub struct ConvertIfToMatchIntention {
pub:
	id   string = 'velvet.convertIfToMatch'
	name string = 'Convert if/else chain to match'
}

struct IfArm {
	value_text string
	body_text  string
}

struct IfChain {
	subject   string
	arms      []IfArm
	else_text string
	has_else  bool
}

fn (_ &ConvertIfToMatchIntention) is_available(ctx IntentionContext) bool {
	pos := tform.lsp_position_to_position(ctx.position)
	element := ctx.containing_file.find_element_at_pos(pos) or { return false }
	if_expr := find_top_if_expr(element) or { return false }
	_ = collect_if_chain(if_expr) or { return false }
	return true
}

fn (_ &ConvertIfToMatchIntention) invoke(ctx IntentionContext) ?lsp.WorkspaceEdit {
	pos := tform.lsp_position_to_position(ctx.position)
	element := ctx.containing_file.find_element_at_pos(pos)?
	if_expr := find_top_if_expr(element)?
	chain := collect_if_chain(if_expr)?

	indent := leading_whitespace(ctx.containing_file.text(), if_expr.text_range().line)
	inner_indent := indent + '\t'

	mut sb := strings.new_builder(256)
	sb.write_string('match ${chain.subject} {\n')

	for arm in chain.arms {
		sb.write_string('${inner_indent}${arm.value_text} {\n')
		sb.write_string(arm.body_text)
		sb.write_string('${inner_indent}}\n')
	}

	if chain.has_else {
		sb.write_string('${inner_indent}else {\n')
		sb.write_string(chain.else_text)
		sb.write_string('${inner_indent}}\n')
	}

	sb.write_string('${indent}}')

	expr_range := if_expr.text_range()
	uri := ctx.containing_file.uri()
	mut diff := file_diff.Diff.for_file(uri)
	diff.replace_range(
		lsp.Range{
			start: lsp.Position{ line: expr_range.line, character: expr_range.column }
			end:   lsp.Position{ line: expr_range.end_line, character: expr_range.end_column }
		},
		sb.str(),
	)
	return diff.to_workspace_edit()
}

// ---------------------------------------------------------------------------
// Chain analysis
// ---------------------------------------------------------------------------

// collect_if_chain recursively walks the if/else-if chain starting at `node`,
// accumulating arms.  Returns none if fewer than 2 comparable arms are found.
fn collect_if_chain(node psi.IfExpression) ?IfChain {
	r := walk_if_chain(node, '', []IfArm{})
	if r.arms.len < 2 {
		return none
	}
	return IfChain{
		subject:   r.subject
		arms:      r.arms
		else_text: r.else_text
		has_else:  r.has_else
	}
}

struct WalkResult {
	arms      []IfArm
	subject   string
	else_text string
	has_else  bool
}

// walk_if_chain is the recursive workhorse for collect_if_chain.
fn walk_if_chain(node psi.IfExpression, subject_in string, arms_in []IfArm) WalkResult {
	cond := node.find_child_by_type(.binary_expression) or {
		return WalkResult{ subject: subject_in, arms: arms_in }
	}

	if cond is psi.BinaryExpression {
		if cond.operator() != '==' {
			return WalkResult{ subject: subject_in, arms: arms_in }
		}

		left := cond.left() or { return WalkResult{ subject: subject_in, arms: arms_in } }
		right := cond.right() or { return WalkResult{ subject: subject_in, arms: arms_in } }
		ltext := left.get_text()
		rtext := right.get_text()

		// Decide the subject on the first arm.
		mut subject := subject_in
		if arms_in.len == 0 {
			if looks_like_literal(ltext) && !looks_like_literal(rtext) {
				subject = rtext
			} else {
				subject = ltext
			}
		}

		// Reject arms where neither side matches the established subject.
		if subject != ltext && subject != rtext {
			return WalkResult{ subject: subject, arms: arms_in }
		}

		value_text := if subject == ltext { rtext } else { ltext }

		body_elem := node.block() or { return WalkResult{ subject: subject, arms: arms_in } }
		mut arms := arms_in.clone()
		arms << IfArm{
			value_text: value_text
			body_text:  extract_block_inner(body_elem.get_text(), '\t\t')
		}

		// Recurse into the else branch if present.
		branch := node.else_branch() or {
			return WalkResult{ subject: subject, arms: arms }
		}

		if branch is psi.IfExpression {
			return walk_if_chain(branch, subject, arms)
		} else {
			return WalkResult{
				subject:   subject
				arms:      arms
				else_text: extract_block_inner(branch.get_text(), '\t\t')
				has_else:  true
			}
		}
	}

	return WalkResult{ subject: subject_in, arms: arms_in }
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

// find_top_if_expr walks up from `element` to find the outermost IfExpression
// at the head of the chain. It records the text range of the highest IfExpression
// seen, then retrieves it from the file at the end to avoid mutable-interface
// smart-cast restrictions.
fn find_top_if_expr(element psi.PsiElement) ?psi.IfExpression {
	mut cursor := element
	mut found_range := psi.TextRange{}
	mut found := false

	for {
		if cursor.element_type() == .if_expression {
			found_range = cursor.text_range()
			found = true
		}
		parent := cursor.parent() or { break }
		et := parent.element_type()
		if et in [.block, .simple_statement, .source_file] {
			break
		}
		cursor = parent
	}

	if !found {
		return none
	}

	// Re-locate the node by range to get a properly typed IfExpression.
	file := cursor.containing_file() or { return none }
	target := file.find_element_at_pos(psi.Position{
		line:      found_range.line
		character: found_range.column
	}) or { return none }

	if target is psi.IfExpression {
		return *target
	}
	// find_element_at_pos returns the leaf; walk up to the IfExpression.
	mut up := target
	for {
		p := up.parent() or { break }
		if p is psi.IfExpression {
			if p.text_range() == found_range {
				return *p
			}
		}
		up = p
	}
	return none
}

// looks_like_literal returns true for simple literal-ish expressions.
fn looks_like_literal(s string) bool {
	if s == 'true' || s == 'false' || s == 'none' || s == 'nil' {
		return true
	}
	if s.len == 0 {
		return false
	}
	c := s[0]
	if c >= `0` && c <= `9` { return true }
	if c == `'` || c == `"` || c == `\`` { return true }
	if c == `.` { return true }
	return false
}

// extract_block_inner strips `{ ... }` braces, removes one leading tab per line,
// and re-indents with `indent`.
fn extract_block_inner(raw string, indent string) string {
	lines := raw.split_into_lines()
	if lines.len < 2 {
		return '${indent}\n'
	}
	inner_lines := lines[1..lines.len - 1]
	mut sb := strings.new_builder(raw.len)
	for line in inner_lines {
		trimmed := if line.starts_with('\t') { line[1..] } else { line }
		sb.write_string('${indent}${trimmed}\n')
	}
	return sb.str()
}
