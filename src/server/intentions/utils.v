module intentions

import analyzer.psi

fn find_declaration_at_pos(file &psi.PsiFile, pos psi.Position) ?psi.PsiNamedElement {
	element := file.find_element_at_pos(pos) or { return none }
	if element !is psi.Identifier {
		return none
	}

	parent := element.parent() or { return none }
	if parent is psi.PsiNamedElement {
		return parent
	}

	if parent.node().type_name == .overridable_operator {
		grand := parent.parent() or { return none }
		if grand is psi.PsiNamedElement {
			return grand
		}
	}

	return none
}

fn find_reference_at_pos(file &psi.PsiFile, pos psi.Position) ?&psi.ReferenceExpression {
	element := file.find_element_at_pos(pos) or { return none }
	parent := element.parent() or { return none }
	if parent is psi.ReferenceExpression {
		return parent
	}

	return none
}

// leading_whitespace returns the leading whitespace of the given 0-based line.
fn leading_whitespace(source string, line int) string {
	lines := source.split_into_lines()
	if line >= lines.len {
		return ''
	}
	raw := lines[line]
	mut end := 0
	for end < raw.len && (raw[end] == ` ` || raw[end] == `\t`) {
		end++
	}
	return raw[..end]
}
