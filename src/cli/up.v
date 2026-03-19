module main

import cli
import term
import core

fn up_cmd(cmd cli.Command) ! {
	core.download_install_vsh()!

	is_nightly := cmd.flags.get_bool('nightly') or { false }
	nightly_flag := if is_nightly { '--nightly' } else { '' }

	command := 'up ${nightly_flag}'
	exit_code := core.call_install_vsh(command)!

	if exit_code != 0 {
		core.errorln('Failed to update ${term.bold('velvet')}')
		return
	}
}
