module server

import lsp
import time
import core.loglib
import workspace.config
import core
import lsp.server.tform
import lsp.server.inspections
import workspace.workspace.compiler
import lsp.server.inspections.psi_inspections

pub fn (mut ls LanguageServer) run_diagnostics_in_bg(uri lsp.DocumentUri) {
	ls.bg.queue(fn [mut ls, uri] () {
		ls.run_diagnostics(uri)
	})
}

pub fn (mut ls LanguageServer) run_diagnostics(uri lsp.DocumentUri) {
	watch := time.new_stopwatch(auto_start: true)
	project_root := ls.project_resolver.resolve(uri)
	ls.reporter.clear(uri)
	file := ls.opened_files[uri] or { core.OpenedFile{psi_file: unsafe { nil }} }
	ls.reporter.run_all_inspections(uri, project_root, ls.cfg.inspections, file)
	ls.reporter.publish(mut ls.writer, uri)

	loglib.with_fields({
		'caller':   @METHOD
		'duration': watch.elapsed().str()
	}).info('Updated diagnostics')
}

pub struct DiagnosticReporter {
pub mut:
	reports map[lsp.DocumentUri][]inspections.Report
mut:
	compiler_path string
}

fn (mut d DiagnosticReporter) run_all_inspections(uri lsp.DocumentUri, project_root string, cfg config.InspectionsConfig, file core.OpenedFile) {
	mut source := compiler.CompilerReportsSource{
		compiler_path: d.compiler_path
	}
	mut compiler_reports := source.process(uri, project_root)
	// `v vet` independently emits unused-parameter warnings.  When the
	// inspection is disabled we must strip them here so the setting is
	// honoured for both the PSI pass and the compiler/vet pass.
	if !cfg.enable_unused_parameter_warning {
		compiler_reports = compiler_reports.filter(
			!it.message.starts_with("unused parameter '")
		)
	}
	// Strip compiler unused-variable/import warnings when the PSI inspection
	// will handle them instead (avoids duplicates).
	if !cfg.enable_unused_variable_warning {
		compiler_reports = compiler_reports.filter(
			!it.message.starts_with("unused variable '")
		)
	}
	if !cfg.enable_unused_import_warning {
		compiler_reports = compiler_reports.filter(
			!it.message.starts_with("unused import '") && !it.message.starts_with('module ')
		)
	}
	d.reports[uri] = compiler_reports

	// PSI-based inspections only run when a live file is open.
	if isnil(file.psi_file) || file.psi_file.is_stub_based() {
		return
	}

	if cfg.enable_unused_parameter_warning {
		mut insp := psi_inspections.UnusedParameterInspection{}
		d.reports[uri] << insp.process(file.psi_file)
	}

	if cfg.enable_unused_variable_warning {
		mut uv := psi_inspections.UnusedVariableInspection{}
		d.reports[uri] << uv.process(file.psi_file)
	}

	if cfg.enable_unused_import_warning {
		mut ui := psi_inspections.UnusedImportInspection{}
		d.reports[uri] << ui.process(file.psi_file)
	}

	// Dead-code inspection — always enabled (catches unreachable statements).
	mut dc := psi_inspections.DeadCodeInspection{}
	d.reports[uri] << dc.process(file.psi_file)

	// Interface compliance check — always enabled (no config flag needed).
	mut iface_insp := psi_inspections.InterfaceComplianceInspection{}
	d.reports[uri] << iface_insp.process(file.psi_file)
}

fn (mut d DiagnosticReporter) clear(uri lsp.DocumentUri) {
	d.reports[uri] = []
}

fn (mut d DiagnosticReporter) publish(mut wr ResponseWriter, uri lsp.DocumentUri) {
	reports := d.reports[uri] or { return }
	wr.publish_diagnostics(lsp.PublishDiagnosticsParams{
		uri:         uri
		diagnostics: reports.map(d.convert_report(it))
	})
}

fn (_ &DiagnosticReporter) convert_report(report inspections.Report) lsp.Diagnostic {
	possibly_unused := report.message.starts_with('unused')
	possibly_unreachable := report.message.starts_with('unreachable')
	possibly_deprecated := report.message.contains('deprecated')
	mut tags := []lsp.DiagnosticTag{}
	if possibly_unused || possibly_unreachable {
		tags << lsp.DiagnosticTag.unnecessary
	}
	if possibly_deprecated {
		tags << lsp.DiagnosticTag.deprecated
	}

	return lsp.Diagnostic{
		range:    tform.text_range_to_lsp_range(report.range)
		severity: match report.kind {
			.error { lsp.DiagnosticSeverity.error }
			.warning { lsp.DiagnosticSeverity.warning }
			.notice { lsp.DiagnosticSeverity.information }
		}
		source:   'velvet'
		message:  report.message
		tags:     tags
	}
}

// publish_diagnostics sends errors, warnings and other diagnostics to the editor
fn (mut wr ResponseWriter) publish_diagnostics(params lsp.PublishDiagnosticsParams) {
	wr.write_notify('textDocument/publishDiagnostics', params)
}
