module intentions

import lsp
import loglib
import strings
import analyzer.psi
import analyzer.psi.types
import server.tform
import server.file_diff

// AddMissingMatchArmsIntention detects a `match` expression whose subject is an
// enum type and offers to insert stub arms for every variant not yet covered.
//
// Registered as a CompilerQuickFix so it fires when the V compiler emits the
// "match must be exhaustive" diagnostic.  The diagnostic position points to the
// variable used as the match subject (the line *before* the match keyword), so
// we search forward from that line to find the MatchExpression.
pub struct AddMissingMatchArmsIntention {
pub:
	id   string = 'velvet.addMissingMatchArms'
	name string = 'Add missing match arms'
}

fn (_ &AddMissingMatchArmsIntention) is_matched_message(msg string) bool {
	return msg.contains('match must be exhaustive')
}

fn (_ &AddMissingMatchArmsIntention) is_available(ctx IntentionContext) bool {
	pos := tform.lsp_position_to_position(ctx.position)
	match_expr := find_nearest_match_from(ctx.containing_file, pos.line) or {
		loglib.info('[AddMissingMatchArms] no match_expression found near line ${pos.line}')
		return false
	}
	// Try fast path: parse missing arms from diagnostic message.
	if missing := missing_arms_from_diagnostics(ctx.diagnostic_messages) {
		if missing.len > 0 {
			loglib.info('[AddMissingMatchArms] available (from diagnostics): ${missing}')
			if _ := match_expr.else_branch() {
				return false
			}
			return true
		}
	}
	// Slow path: infer enum type from PSI.
	_ = missing_enum_arms(match_expr) or {
		loglib.info('[AddMissingMatchArms] missing_enum_arms returned none')
		return false
	}
	return true
}

fn (_ &AddMissingMatchArmsIntention) invoke(ctx IntentionContext) ?lsp.WorkspaceEdit {
	pos := tform.lsp_position_to_position(ctx.position)
	match_expr := find_nearest_match_from(ctx.containing_file, pos.line)?

	// Prefer fast path: extract missing arms directly from the diagnostic message.
	missing := if diag_missing := missing_arms_from_diagnostics(ctx.diagnostic_messages) {
		if diag_missing.len > 0 { diag_missing } else { missing_enum_arms(match_expr)? }
	} else {
		missing_enum_arms(match_expr)?
	}
	if missing.len == 0 {
		return none
	}

	tr := match_expr.text_range()
	close_line := tr.end_line

	indent := leading_whitespace(ctx.containing_file.text(), tr.line)
	arm_indent := indent + '\t'

	mut sb := strings.new_builder(64 * missing.len)
	for field_name in missing {
		sb.write_string('${arm_indent}.${field_name} {\n')
		sb.write_string('${arm_indent}\t// TODO: implement\n')
		sb.write_string('${arm_indent}}\n')
	}

	uri := ctx.containing_file.uri()
	mut diff := file_diff.Diff.for_file(uri)
	// Insert the new arms just before the closing `}` of the match.
	// append_as_prev_line(close_line, text) places `text\n` at position
	// {line: close_line, char: 0}, pushing the `}` down — exactly what we want.
	// Trim the trailing newline from sb since append_as_prev_line adds one.
	diff.append_as_prev_line(close_line, sb.str().trim_right('\n'))
	return diff.to_workspace_edit()
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

// find_nearest_match_from walks the PSI tree and returns the MatchExpression
// whose span contains or is closest to cursor_line.  It collects all match
// expressions in the file, then picks:
//   1. The innermost one whose range contains cursor_line (line >= open AND
//      line <= close), or
//   2. The first one whose opening line is immediately after cursor_line.
// This handles both cases Zed produces:
//   a) cursor is on the `d :=` line (before the match) → forward search wins
//   b) cursor is inside the match body (lightbulb hover) → containment wins
fn find_nearest_match_from(file &psi.PsiFile, cursor_line int) ?psi.MatchExpression {
	mut walker := psi.new_psi_tree_walker(file.root())
	defer { walker.free() }

	mut best := ?psi.MatchExpression(none)
	mut best_dist := int(0x7fff_ffff)

	for {
		element := walker.next() or { break }
		if element.element_type() != .match_expression {
			continue
		}
		if element !is psi.MatchExpression {
			continue
		}
		me := element as psi.MatchExpression
		r := me.text_range()

		// Case 1: cursor is inside this match expression — perfect match.
		if cursor_line >= r.line && cursor_line <= r.end_line {
			// Prefer the innermost (smallest span).
			span := r.end_line - r.line
			if span < best_dist {
				best = me
				best_dist = span
			}
			continue
		}

		// Case 2: cursor is before the match — find the closest one ahead.
		if best == none && r.line > cursor_line {
			dist := r.line - cursor_line
			if dist < best_dist {
				best = me
				best_dist = dist
			}
		}
	}
	return best
}

// missing_enum_arms returns the enum variant names not covered by match_expr.
// Returns none when: the subject isn't an enum, an else arm exists, the enum
// declaration can't be found, or all variants are already covered.
fn missing_enum_arms(match_expr psi.MatchExpression) ?[]string {
	if _ := match_expr.else_branch() {
		loglib.info('[AddMissingMatchArms] skipped: match has else branch')
		return none
	}

	subject := match_expr.expression() or {
		loglib.info('[AddMissingMatchArms] skipped: match has no condition child')
		return none
	}
	subject_type := psi.infer_type(subject)
	loglib.info('[AddMissingMatchArms] subject_type = ${subject_type.readable_name()} (subject text = ${subject.get_text()})')

	if subject_type !is types.EnumType {
		loglib.info('[AddMissingMatchArms] skipped: subject is not an enum type')
		return none
	}
	enum_type := subject_type as types.EnumType
	loglib.info('[AddMissingMatchArms] enum_type = ${enum_type.qualified_name()}')

	enum_decl := find_enum_declaration(enum_type) or {
		loglib.info('[AddMissingMatchArms] skipped: enum declaration not found for ${enum_type.qualified_name()}')
		return none
	}
	loglib.info('[AddMissingMatchArms] found enum decl: ${enum_decl.name()}')

	all_fields := enum_decl.fields()
	mut all_names := []string{cap: all_fields.len}
	for f in all_fields {
		if f is psi.EnumFieldDeclaration {
			all_names << f.name()
		}
	}
	loglib.info('[AddMissingMatchArms] all_names = ${all_names}')
	if all_names.len == 0 {
		loglib.info('[AddMissingMatchArms] skipped: enum has no fields')
		return none
	}

	covered := covered_arm_names(match_expr)
	loglib.info('[AddMissingMatchArms] covered = ${covered.keys()}')

	mut missing := []string{cap: all_names.len}
	for name in all_names {
		if name !in covered {
			missing << name
		}
	}
	loglib.info('[AddMissingMatchArms] missing = ${missing}')

	return if missing.len == 0 { none } else { missing }
}

// covered_arm_names collects the enum field names already present in existing arms.
fn covered_arm_names(match_expr psi.MatchExpression) map[string]bool {
	mut covered := map[string]bool{}
	for arm in match_expr.arms() {
		collect_enum_field_names(arm, mut covered)
	}
	return covered
}

// collect_enum_field_names recursively walks element, harvesting .variant names
// from enum_fetch nodes, stopping before block bodies.
fn collect_enum_field_names(element psi.PsiElement, mut out map[string]bool) {
	if element.node().type_name == .enum_fetch {
		if ident := element.find_child_by_type(.identifier) {
			out[ident.get_text()] = true
		}
		return
	}
	for child in element.children() {
		if child.node().type_name == .block {
			break
		}
		collect_enum_field_names(child, mut out)
	}
}

// missing_arms_from_diagnostics extracts the missing enum variant names from
// the "match must be exhaustive" compiler diagnostic message.
// The message format is:
//   match must be exhaustive (add match branches for: `.a`, `.b`, `.c` or `else {}` at the end)
// Returns none when no such diagnostic is present in the list.
fn missing_arms_from_diagnostics(messages []string) ?[]string {
	for msg in messages {
		if !msg.contains('match must be exhaustive') {
			continue
		}
		// Extract the portion between 'for: ' and ' or `else`'
		after_for := msg.all_after('for: ')
		if after_for == msg {
			continue
		}
		variant_part := after_for.all_before(' or `else')
		mut names := []string{}
		for raw in variant_part.split(', ') {
			// Each token looks like `.south` — strip backticks and leading dot.
			name := raw.trim('`').trim_string_left('.')
			if name.len > 0 {
				names << name
			}
		}
		if names.len > 0 {
			return names
		}
	}
	return none
}

// find_enum_declaration looks up the EnumDeclaration across all stub index locations.
fn find_enum_declaration(enum_type types.EnumType) ?psi.EnumDeclaration {
	qname := enum_type.qualified_name()
	bare := enum_type.name()

	$for kind in psi.StubIndexLocationKind.values {
		candidates := stubs_index.get_all_elements_from_by_key(kind.value, .enums)
		for el in candidates {
			if el is psi.EnumDeclaration {
				if el.name() == bare || el.get_type().qualified_name() == qname {
					return *el
				}
			}
		}
	}
	return none
}
