module main

import cli
import os
import workspace.config
import term
import core

fn init_cmd(cmd cli.Command) ! {
	pwd := os.getwd()
	if pwd == '' {
		return error('Cannot get current working directory')
	}

	directory_for_config := os.join_path(pwd, config.analyzer_local_configs_folder_name)
	if !os.exists(directory_for_config) {
		os.mkdir_all(directory_for_config) or {
			return error("Cannot create '${directory_for_config}' directory for config: ${err}")
		}

		println("${term.green('✓')} Created '${config.analyzer_local_configs_folder_name}' directory for config")
	}

	config_file := os.join_path(directory_for_config, config.analyzer_config_name)
	if os.exists(config_file) {
		// Refuse to overwrite silently; show the operator exactly what exists
		// so they can make an informed decision about merging or deleting.
		existing := os.read_file(config_file) or { '<could not read file: ${err}>' }
		core.warnln("Config file '${config_file}' already exists. Refusing to overwrite.")
		println('')
		println('Existing config:')
		println('----------------')
		println(existing)
		println('----------------')
		println("To reinitialise, delete '${config_file}' and run 'velvet init' again.")
		return
	}

	os.write_file(config_file, config.default) or {
		return error("Cannot write config file '${config_file}': ${err}")
	}

	println("${term.green('✓')} Successfully created config file '${config_file}'")
}
