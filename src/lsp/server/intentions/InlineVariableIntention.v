module intentions

import lsp
import core.psi
import lsp.server.tform
import lsp.server.file_diff

// InlineVariableIntention is the inverse of ExtractVariableIntention.
//
// When the cursor sits on a short variable declaration (`x := <expr>`), this
// action:
//   1. Replaces every subsequent reference to `x` in the enclosing block with
//      the original RHS expression text.
//   2. Deletes the declaration line.
//
// The intention is only available when:
//   - The cursor is on (or inside) a VarDeclaration that declares exactly one
//     variable.
//   - That variable is referenced at least once in the enclosing block.
pub struct InlineVariableIntention {
pub:
	id   string = 'velvet.inlineVariable'
	name string = 'Inline variable'
}

fn (_ &InlineVariableIntention) is_available(ctx IntentionContext) bool {
	pos := tform.lsp_position_to_position(ctx.position)
	_ = find_inline_target(ctx.containing_file, pos) or { return false }
	return true
}

fn (_ &InlineVariableIntention) invoke(ctx IntentionContext) ?lsp.WorkspaceEdit {
	pos := tform.lsp_position_to_position(ctx.position)
	target := find_inline_target(ctx.containing_file, pos)?

	uri := ctx.containing_file.uri()
	mut diff := file_diff.Diff.for_file(uri)

	// Replace each reference with the RHS text.
	for ref_range in target.ref_ranges {
		diff.replace_range(ref_range, target.rhs_text)
	}

	// Remove the declaration line (start of line → start of next line).
	decl_line := target.decl_range.line
	diff.remove_lines(decl_line, decl_line + 1)

	return diff.to_workspace_edit()
}

// ---------------------------------------------------------------------------
// Internal helpers
// ---------------------------------------------------------------------------

struct InlineTarget {
	decl_range psi.TextRange
	rhs_text   string
	ref_ranges []lsp.Range
}

fn find_inline_target(file &psi.PsiFile, pos psi.Position) ?InlineTarget {
	element := file.find_element_at_pos(pos) or { return none }
	var_decl := find_var_decl_ancestor(element)?

	// Only inline when exactly one variable is declared.
	vars := var_decl.vars()
	if vars.len != 1 {
		return none
	}

	raw_var := vars[0]
	if raw_var !is psi.VarDefinition {
		return none
	}
	var_name := if raw_var is psi.VarDefinition { raw_var.name() } else { '' }
	if var_name == '' || var_name == '_' || var_name.starts_with('_') {
		return none
	}

	rhs_text := rhs_of_var_decl(var_decl, file)?

	enclosing_block := var_decl.parent_of_type(.block) or { return none }
	decl_range := var_decl.text_range()

	mut ref_ranges := []lsp.Range{}
	mut block_walker := psi.new_tree_walker(enclosing_block.node())
	defer { block_walker.free() }

	for {
		inner_node := block_walker.next() or { break }
		if inner_node.type_name != .reference_expression {
			continue
		}
		inner_elem := psi.create_element(inner_node, file)
		if inner_elem is psi.ReferenceExpression {
			ref_tr := inner_elem.text_range()
			if ref_tr.line < decl_range.line {
				continue
			}
			if ref_tr.line == decl_range.line && ref_tr.column <= decl_range.column {
				continue
			}
			if _ := inner_elem.qualifier() {
				continue
			}
			if inner_elem.name() == var_name {
				ref_ranges << lsp.Range{
					start: lsp.Position{ line: ref_tr.line, character: ref_tr.column }
					end:   lsp.Position{ line: ref_tr.end_line, character: ref_tr.end_column }
				}
			}
		}
	}

	if ref_ranges.len == 0 {
		return none
	}

	return InlineTarget{
		decl_range: decl_range
		rhs_text:   rhs_text
		ref_ranges: ref_ranges
	}
}

// find_var_decl_ancestor walks up the PSI tree to find an enclosing VarDeclaration.
fn find_var_decl_ancestor(element psi.PsiElement) ?psi.VarDeclaration {
	mut cursor := element
	for {
		// Use element_type() comparison instead of `is` on the interface to avoid
		// the mutable-interface smart-cast restriction.
		if cursor.element_type() == .var_declaration {
			// Re-create as VarDeclaration via create_element so the type is concrete.
			created := psi.create_element(cursor.node(), cursor.containing_file())
			if created is psi.VarDeclaration {
				return *created
			}
		}
		et := cursor.element_type()
		if et in [.source_file, .block, .function_declaration] {
			return none
		}
		cursor = cursor.parent() or { return none }
	}
	return none
}

// rhs_of_var_decl returns the text of the RHS initializer expression.
fn rhs_of_var_decl(decl psi.VarDeclaration, file &psi.PsiFile) ?string {
	// VarDeclaration structure:
	//   var_declaration
	//     var_definition_list  ← LHS
	//     expression_list      ← RHS
	last := decl.last_child() or { return none }
	exprs := last.children()
	if exprs.len == 0 {
		return none
	}
	return exprs[0].get_text()
}
