module server

import lsp
import analyzer
import time
import loglib

// apply_incremental_change applies a single LSP incremental content-change
// event to `source` and returns the updated string.
//
// The LSP spec (§3.17.2) requires:
//   "To mirror the content of a document using change events: start with the
//   same initial content, apply the 'textDocument/didChange' notifications in
//   the order you receive them, apply the TextDocumentContentChangeEvents in a
//   single notification in the order you receive them."
//
// Each event carries a Range (start/end line+character) and replacement text.
// A zero-length range (start == end) is a pure insertion; a range that spans
// the whole document is a full replacement. Both are handled by the same splice.
fn apply_incremental_change(source string, change lsp.TextDocumentContentChangeEvent) string {
	r := change.range

	// Convert LSP (line, character) positions to byte offsets.
	// `character` is a UTF-16 code-unit index per spec; for the ASCII-heavy
	// V source files that velvet processes, UTF-16 units equal byte offsets.
	mut start_off := 0
	mut end_off := 0
	mut cur_line := 0
	mut cur_off := 0

	for cur_off <= source.len {
		if cur_line == r.start.line {
			start_off = cur_off + r.start.character
		}
		if cur_line == r.end.line {
			end_off = cur_off + r.end.character
			break
		}
		// Advance past the newline that ends this line.
		next := source.index_after('\n', cur_off) or {
			// No more newlines — end of document reached before r.end.line.
			// Clamp end (and start if not yet set) to source.len.
			if cur_line <= r.start.line {
				start_off = source.len
			}
			end_off = source.len
			break
		}
		cur_off = next + 1
		cur_line++
	}

	// Safety clamps — a malformed range must never panic.
	if start_off > source.len {
		start_off = source.len
	}
	if end_off > source.len {
		end_off = source.len
	}
	if start_off > end_off {
		return source // malformed range — no-op
	}

	return source[..start_off] + change.text + source[end_off..]
}

pub fn (mut ls LanguageServer) did_change(params lsp.DidChangeTextDocumentParams) {
	uri := params.text_document.uri.normalize()
	mut file := ls.opened_files[uri] or {
		loglib.with_fields({
			'uri':    uri.str()
			'params': params.str()
			'caller': @METHOD
		}).info('File not opened')
		return
	}

	// Apply every change event in order (LSP spec §3.17.2).
	// For full-sync clients (or clients that send a single whole-document
	// change with a zeroed range) this collapses to a single assignment.
	mut new_content := file.psi_file.source_text
	for change in params.content_changes {
		new_content = apply_incremental_change(new_content, change)
	}

	file.psi_file.reparse(new_content, mut ls.main_parser)
	file.version++
	ls.opened_files[uri] = analyzer.OpenedFile{
		uri:      uri
		version:  file.version
		psi_file: file.psi_file
	}

	ls.indexing_mng.indexer.mark_as_dirty(uri.path(), new_content) or {
		loglib.with_fields({
			'uri':    uri.str()
			'params': params.str()
			'caller': @METHOD
			'err':    err.str()
		}).error('Error marking document as dirty')
	}

	watch := time.new_stopwatch(auto_start: true)
	ls.indexing_mng.update_stub_indexes([file.psi_file])

	type_cache.clear()
	resolve_cache.clear()
	enum_fields_cache = map[string]int{}

	loglib.with_fields({
		'caller':   @METHOD
		'duration': watch.elapsed().str()
	}).info('Updated stub indexes')

	loglib.with_fields({
		'uri': uri.str()
	}).info('Reparsed file')
}
