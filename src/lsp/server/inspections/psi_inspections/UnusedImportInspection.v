module psi_inspections

import core.psi
import lsp.server.inspections

// UnusedImportInspection warns when an import is declared but never referenced
// in the file body. Imports whose last path component (or alias) starts with `_`
// are intentionally suppressed, as is the blank import `_`.
//
// Detection strategy: walk every import spec in the file and collect the name
// (alias if present, otherwise the last path component). Then do a single pass
// over all reference expressions and selector-expression qualifiers in the file
// and mark each collected name as used if a match is found.  Any import whose
// name was never seen is reported.
pub struct UnusedImportInspection {}

pub fn (mut _ UnusedImportInspection) process(psi_file &psi.PsiFile) []inspections.Report {
	mut reports := []inspections.Report{}

	// --- Phase 1: collect imports ---
	// Each entry: name → TextRange derived from the import name node itself.
	mut import_ranges := map[string]psi.TextRange{}
	mut import_order := []string{}

	mut walker := psi.new_tree_walker(psi_file.root().node())
	defer { walker.free() }

	for {
		ast_node := walker.next() or { break }
		if ast_node.type_name != .import_declaration {
			continue
		}
		decl_elem := psi.create_element(ast_node, psi_file)
		if decl_elem !is psi.ImportDeclaration {
			continue
		}
		if decl_elem is psi.ImportDeclaration {
			spec := decl_elem.spec() or { continue }
			name := spec.import_name()
			if name == '' || name == '_' || name.starts_with('_') {
				continue
			}
			// Selective imports expose individual symbols, not a module qualifier.
			if _ := spec.selective_list() {
				continue
			}
			// Derive the range from the last part of the import path (or alias).
			// identifier_text_range() is package-private, so we access the node
			// directly: alias last-child if present, otherwise last path part.
			range := if alias := spec.alias() {
				if id := alias.last_child_or_stub() {
					id.text_range()
				} else {
					spec.text_range()
				}
			} else if last_part := spec.last_part() {
				last_part.text_range()
			} else {
				spec.text_range()
			}

			import_ranges[name] = range
			import_order << name
		}
	}

	if import_ranges.len == 0 {
		return reports
	}

	// --- Phase 2: scan reference expressions for module qualifiers ---
	// A qualified call like `os.getenv(...)` has a selector_expression whose
	// first child is a reference_expression whose text is the module name.
	mut used := map[string]bool{}

	mut ref_walker := psi.new_tree_walker(psi_file.root().node())
	defer { ref_walker.free() }

	for {
		ast_node := ref_walker.next() or { break }
		if ast_node.type_name != .reference_expression {
			continue
		}
		elem := psi.create_element(ast_node, psi_file)
		if elem is psi.ReferenceExpression {
			// Only interested in qualifier positions (first child of a selector).
			parent := elem.parent() or { continue }
			if parent.element_type() != .selector_expression {
				continue
			}
			first := parent.first_child() or { continue }
			if !first.is_equal(elem) {
				continue
			}
			n := elem.name()
			if n in import_ranges {
				used[n] = true
			}
		}
	}

	// --- Phase 3: emit warnings for every unused import ---
	for name in import_order {
		if used[name] {
			continue
		}
		range := import_ranges[name] or { continue }
		reports << inspections.Report{
			kind:    .warning
			code:    'unused_import'
			message: "unused import '${name}'"
			range:   range
		}
	}

	return reports
}
