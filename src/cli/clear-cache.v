module main

import cli
import os
import workspace.config
import core

fn clear_cache_cmd(_ cli.Command) ! {
	global_config_path := config.analyzer_caches_path
	if !os.exists(global_config_path) {
		core.warnln('No global cache found at: ${global_config_path}')
		return
	}

	if !os.is_dir(global_config_path) {
		core.warnln('Global cache directory is not a directory: ${global_config_path}')
		return
	}

	println('Clearing cache...')
	println('Found global cache at: ${global_config_path}')

	os.rmdir_all(global_config_path) or { core.errorln('Failed to clear cache: ${err}') }

	core.successln('Cache cleared')
}
