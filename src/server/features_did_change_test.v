module server

// Tests for textDocument/didChange.

import lsp
import os
import analyzer
import analyzer.psi
import analyzer.parser

fn new_didchange_ls() &LanguageServer {
	mut ls := LanguageServer.new(analyzer.IndexingManager.new())
	ls.setup_toolchain()
	ls.setup_vpaths()
	return ls
}

fn open_didchange_file(mut ls LanguageServer, filename string, content string) lsp.DocumentUri {
	uri := lsp.document_uri_from_path(os.join_path(os.vtmp_dir(), filename))
	abs := uri.path()
	os.write_file(abs, content) or {}

	mut p := parser.Parser.new()
	defer { p.free() }
	res := p.parse_code(content)
	psi_file := psi.new_psi_file(abs, res.tree, res.source_text)
	ls.opened_files[uri] = analyzer.OpenedFile{
		uri:      uri
		version:  0
		psi_file: psi_file
	}
	return uri
}

// send_did_change_full sends a full-document replacement as an incremental
// event.  It encodes the replacement as a single change that spans the entire
// document by using a range that starts at {0,0} and ends past the last line.
// This is how well-behaved clients (e.g. Zed) send a full sync when they
// have not yet computed a diff.  The end line is set to a large sentinel value
// so that the offset loop clamps it to source.len regardless of actual length.
fn send_did_change(mut ls LanguageServer, uri lsp.DocumentUri, new_content string) {
	ls.did_change(lsp.DidChangeTextDocumentParams{
		text_document:   lsp.VersionedTextDocumentIdentifier{
			uri:     uri
			version: 2
		}
		content_changes: [lsp.TextDocumentContentChangeEvent{
			range: lsp.Range{
				start: lsp.Position{ line: 0, character: 0 }
				end:   lsp.Position{ line: 999999, character: 0 }
			}
			text: new_content
		}]
	})
}

fn test_did_change_updates_source_text() {
	mut ls := new_didchange_ls()
	src := 'module main\n\nfn main() {\n\tx := 1\n}\n'
	uri := open_didchange_file(mut ls, 'didchange_update.v', src)

	new_content := 'module main\n\nfn main() {\n\tx := 999\n}\n'
	send_did_change(mut ls, uri, new_content)

	file := ls.get_file(uri) or {
		assert false, 'file should still be tracked after didChange'
		return
	}
	assert file.psi_file.source_text == new_content, 'source_text should reflect the new content after didChange'
}

fn test_did_change_version_increments() {
	mut ls := new_didchange_ls()
	src := 'module main\n\nfn main() {}\n'
	uri := open_didchange_file(mut ls, 'didchange_version.v', src)

	file_before := ls.get_file(uri) or {
		assert false, 'file should be open'
		return
	}
	version_before := file_before.version

	send_did_change(mut ls, uri, 'module main\n\nfn main() {\n\ty := 1\n}\n')

	file_after := ls.get_file(uri) or {
		assert false, 'file should still be open after didChange'
		return
	}
	assert file_after.version > version_before, 'version should increment after didChange'
}

fn test_did_change_incremental_range() {
	mut ls := new_didchange_ls()
	src := 'module main\n\nfn main() {\n\tx := 1\n}\n'
	uri := open_didchange_file(mut ls, 'didchange_incremental.v', src)

	// Replace "x := 1" (line 3, chars 1-6) with "y := 42"
	ls.did_change(lsp.DidChangeTextDocumentParams{
		text_document:   lsp.VersionedTextDocumentIdentifier{
			uri:     uri
			version: 2
		}
		content_changes: [lsp.TextDocumentContentChangeEvent{
			range: lsp.Range{
				start: lsp.Position{ line: 3, character: 1 }
				end:   lsp.Position{ line: 3, character: 7 }
			}
			text: 'y := 42'
		}]
	})

	file := ls.get_file(uri) or {
		assert false, 'file should be tracked after incremental didChange'
		return
	}
	assert file.psi_file.source_text.contains('y := 42'),
		'incremental change should be applied'
	assert !file.psi_file.source_text.contains('x := 1'),
		'old text should be replaced'
}

fn test_did_change_incremental_multiple_events() {
	mut ls := new_didchange_ls()
	src := 'module main\n\nfn main() {\n\ta := 1\n\tb := 2\n}\n'
	uri := open_didchange_file(mut ls, 'didchange_incremental_multi.v', src)

	// Two edits in the same notification: change 'a' to 'x' and 'b' to 'y'.
	// NOTE: positions are computed on the *original* content for the first
	// event, then on the result of that for the second — so apply in order.
	// We use non-overlapping single-character replacements to keep it simple.
	ls.did_change(lsp.DidChangeTextDocumentParams{
		text_document:   lsp.VersionedTextDocumentIdentifier{
			uri:     uri
			version: 2
		}
		content_changes: [
			lsp.TextDocumentContentChangeEvent{
				range: lsp.Range{
					start: lsp.Position{ line: 3, character: 1 }
					end:   lsp.Position{ line: 3, character: 2 }
				}
				text: 'x'
			},
			lsp.TextDocumentContentChangeEvent{
				range: lsp.Range{
					start: lsp.Position{ line: 4, character: 1 }
					end:   lsp.Position{ line: 4, character: 2 }
				}
				text: 'y'
			},
		]
	})

	file2 := ls.get_file(uri) or {
		assert false, 'file should be tracked'
		return
	}
	assert file2.psi_file.source_text.contains('x := 1'), 'first incremental edit should apply'
	assert file2.psi_file.source_text.contains('y := 2'), 'second incremental edit should apply'
}

fn test_did_change_unopened_file_no_crash() {
	mut ls := new_didchange_ls()

	ghost_uri := lsp.document_uri_from_path(os.join_path(os.vtmp_dir(), 'velvet_ghost_xyz_never_opened.v'))
	ls.did_change(lsp.DidChangeTextDocumentParams{
		text_document:   lsp.VersionedTextDocumentIdentifier{
			uri:     ghost_uri
			version: 1
		}
		content_changes: [lsp.TextDocumentContentChangeEvent{ text: 'module main\n' }]
	})

	// Server must remain functional after the spurious change.
	src := 'module main\n\nfn main() {}\n'
	uri := open_didchange_file(mut ls, 'didchange_alive.v', src)
	_ := ls.get_file(uri) or {
		assert false, 'server should remain functional after spurious didChange'
		return
	}
}
