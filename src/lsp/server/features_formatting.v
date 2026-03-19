module server

import lsp
import os
import time
import lsp.server.tform
import core.loglib

const temp_formatting_file_path = os.join_path(os.temp_dir(), 'velvet-formatting-temp.v')

// FmtResult holds the output captured from a `v fmt` subprocess.
struct FmtResult {
	output    string
	stderr    string
	code      int
	timed_out bool
}

pub fn (mut ls LanguageServer) formatting(params lsp.DocumentFormattingParams) ![]lsp.TextEdit {
	uri := params.text_document.uri.normalize()
	file := ls.get_file(uri) or { return error('Cannot format not opened file') }

	os.write_file(temp_formatting_file_path, file.psi_file.source_text) or {
		return error('Cannot write temp file for formatting: ${err}')
	}

	loglib.with_fields({
		'uri': file.uri.str()
	}).info('Formatting file')

	// Run `v fmt` under a hard deadline.  A goroutine executes the process
	// and sends its result on a buffered channel; the select below either
	// receives the result or fires the timeout arm and kills any orphaned
	// v.exe/v process by name.
	fmt_ch := chan FmtResult{cap: 1}

	spawn fn [mut ls, fmt_ch] () {
		mut p := ls.launch_tool('fmt', os.norm_path(temp_formatting_file_path)) or {
			fmt_ch <- FmtResult{ timed_out: false, code: 1, stderr: err.str() }
			return
		}
		defer { p.close() }
		p.run()
		out := p.stdout_slurp()
		p.wait()
		err_out := p.stderr_slurp()
		fmt_ch <- FmtResult{
			output: out
			stderr: err_out
			code:   p.code
		}
	}()

	mut fmt_result := FmtResult{}
	select {
		r := <-fmt_ch {
			fmt_result = r
		}
		15 * time.second {
			loglib.with_fields({
				'uri': file.uri.str()
			}).warn('velvet: v fmt timed out; killing orphaned v.exe processes')
			$if windows {
				os.system('taskkill /F /IM v.exe >nul 2>&1')
			} $else {
				os.system('pkill -9 -f "v fmt" 2>/dev/null')
			}
			return error('Formatting timed out')
		}
	}

	loglib.with_fields({
		'code':      fmt_result.code.str()
		'timed_out': fmt_result.timed_out.str()
	}).info('Formatting finished')

	mut output := fmt_result.output
	$if windows {
		output = output.replace('\r\r', '\r')
	}

	if fmt_result.code != 0 {
		errors := fmt_result.stderr.trim_space()
		ls.client.show_message(errors, .info)
		return error('Formatting failed: ${errors}')
	}

	return [
		lsp.TextEdit{
			range:    tform.text_range_to_lsp_range(file.psi_file.root().text_range())
			new_text: output
		},
	]
}
