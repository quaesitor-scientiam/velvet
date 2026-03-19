module server

import lsp
import core.loglib
import json
import lsp.server.intentions

pub struct IntentionData {
pub:
	file_uri string
	position lsp.Position
}

pub fn (mut ls LanguageServer) execute_command(params lsp.ExecuteCommandParams) ? {
	arguments := json.decode([]string, params.arguments) or { []string{} }

	argument := json.decode(IntentionData, arguments[0]) or {
		loglib.with_fields({
			'command':  params.command
			'argument': params.arguments
		}).warn('Got invalid argument')
		return
	}

	file_uri := argument.file_uri
	file := ls.get_file(file_uri)?
	pos := argument.position
	// Re-populate diagnostic messages so invoke() has the same information
	// that is_available() had when the action was offered.
	stored_reports := ls.reporter.reports[file_uri] or { [] }
	mut diag_messages := []string{}
	for r in stored_reports {
		diag_messages << r.message
	}
	ctx := intentions.IntentionContext.with_messages(file.psi_file, pos, diag_messages)

	if intention := ls.intentions[params.command] {
		edits := intention.invoke(ctx) or { return }
		ls.client.apply_edit(edit: edits)
		return
	}
	if qf := ls.compiler_quick_fixes[params.command] {
		edits := qf.invoke(ctx) or { return }
		ls.client.apply_edit(edit: edits)
		return
	}

	loglib.with_fields({
		'command': params.command
	}).warn('Unknown command')
}
