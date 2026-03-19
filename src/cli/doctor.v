module main

import cli
import os
import term
import workspace.config

fn doctor_cmd(cmd cli.Command) ! {
	println('velvet doctor')
	println('=============')
	println('')

	// --- V toolchain ---
	println('${term.bold('V Toolchain')}')
	vexe := find_v_executable()
	if vexe == '' {
		println('  V executable : ${term.red('not found')}')
		println('  V version    : ${term.red('unknown')} (cannot run v without finding it)')
	} else {
		println('  V executable : ${term.green(vexe)}')
		version := run_cmd(vexe, ['version']) or { '<error: ${err}>' }
		println('  V version    : ${version.trim_space()}')
	}
	println('')

	// --- Config file ---
	println('${term.bold('Config File')}')
	global_config := config.analyzer_global_config_path
	local_config := find_local_config()

	if local_config != '' {
		println('  Active config : ${term.green(local_config)} (local)')
		print_config_contents(local_config)
	} else if os.exists(global_config) {
		println('  Active config : ${term.green(global_config)} (global)')
		print_config_contents(global_config)
	} else {
		println('  Active config : ${term.yellow('none')} (no local .velvet/config.toml and no global config found)')
		println('  Expected global config path: ${global_config}')
		println('  Run ${term.bold("velvet init")} inside your project to create a local config.')
	}
	println('')

	// --- Cache directory ---
	println('${term.bold('Cache Directory')}')
	cache_dir := config.analyzer_caches_path
	if os.exists(cache_dir) {
		size := dir_size_human(cache_dir)
		println('  Path : ${term.green(cache_dir)}')
		println('  Size : ${size}')
	} else {
		println('  Path : ${term.yellow(cache_dir)}')
		println('  Size : ${term.yellow('0 B')} (directory does not exist yet)')
	}
	println('')

	// --- Index file ---
	println('${term.bold('Index')}')
	index_path := find_index_file(cache_dir)
	if index_path != '' {
		println('  Index file : ${term.green(index_path)}')
	} else {
		println('  Index file : ${term.yellow('not found')} (will be created on first run)')
	}
	println('')

	// --- Log file ---
	println('${term.bold('Log File')}')
	log_path := os.join_path(config.analyzer_logs_path, config.analyzer_log_file_name)
	if os.exists(log_path) {
		info := os.stat(log_path) or { os.Stat{} }
		size_str := bytes_to_human(info.size)
		println('  Path : ${term.green(log_path)}')
		println('  Size : ${size_str}')
	} else {
		println('  Path : ${term.yellow(log_path)}')
		println('  Size : ${term.yellow('0 B')} (no log written yet)')
	}
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

fn find_v_executable() string {
	// Check PATH candidates.
	for name in ['v', 'v.exe'] {
		found := os.find_abs_path_of_executable(name) or { continue }
		return found
	}
	// Also check VROOT if set.
	if vroot := os.getenv_opt('VROOT') {
		vexe := os.join_path(vroot, $if windows { 'v.exe' } $else { 'v' })
		if os.is_file(vexe) {
			return vexe
		}
	}
	return ''
}

fn run_cmd(exe string, args []string) !string {
	mut p := os.new_process(exe)
	p.set_args(args)
	p.set_redirect_stdio()
	p.run()
	output := p.stdout_slurp()
	p.wait()
	p.close()
	return output
}

fn find_local_config() string {
	pwd := os.getwd()
	local := os.join_path(pwd, config.analyzer_local_configs_folder_name, config.analyzer_config_name)
	if os.exists(local) {
		return local
	}
	return ''
}

fn print_config_contents(path string) {
	content := os.read_file(path) or {
		println('  ${term.red('(could not read file: ${err})')}')
		return
	}
	println('  Contents:')
	for line in content.split_into_lines() {
		println('    ${line}')
	}
}

fn find_index_file(cache_dir string) string {
	if !os.exists(cache_dir) {
		return ''
	}
	entries := os.ls(cache_dir) or { return '' }
	for entry in entries {
		if entry.ends_with('.index') || entry.ends_with('.idx') || entry == 'index' {
			return os.join_path(cache_dir, entry)
		}
	}
	// Recurse one level (cache_dir may contain commit-stamped subdirs).
	for entry in entries {
		sub := os.join_path(cache_dir, entry)
		if os.is_dir(sub) {
			found := find_index_file(sub)
			if found != '' {
				return found
			}
		}
	}
	return ''
}

fn dir_size_human(path string) string {
	total := dir_size_bytes(path)
	return bytes_to_human(u64(total))
}

fn dir_size_bytes(path string) i64 {
	mut total := i64(0)
	entries := os.ls(path) or { return 0 }
	for entry in entries {
		full := os.join_path(path, entry)
		if os.is_dir(full) {
			total += dir_size_bytes(full)
		} else {
			info := os.stat(full) or { continue }
			total += i64(info.size)
		}
	}
	return total
}

fn bytes_to_human(b u64) string {
	if b < 1024 {
		return '${b} B'
	}
	kb := f64(b) / 1024.0
	if kb < 1024 {
		return '${kb:.1f} KB'
	}
	mb := kb / 1024.0
	if mb < 1024 {
		return '${mb:.1f} MB'
	}
	gb := mb / 1024.0
	return '${gb:.2f} GB'
}
