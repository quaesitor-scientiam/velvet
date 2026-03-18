module compiler

import os
import time

// CompilerResult mirrors server.ProcessResult but lives in this module so
// that the compiler package does not need to import server.
struct CompilerResult {
	output    string
	exit_code int
	timed_out bool
}

// exec_compiler_with_timeout runs `cmd` under a hard 30-second deadline.
//
// A goroutine executes `os.execute(cmd)` and sends the result on a buffered
// channel.  The caller waits with a `select` timeout.  If the deadline fires,
// velvet kills every `v.exe` / `v` process by name (best-effort) so that
// orphaned compiler processes do not accumulate in the background.
//
// NOTE: V's `select` timeout arm requires a compile-time integer literal of
// nanoseconds, not a time.Duration variable, so the 30 s value is hard-coded
// here rather than referenced from a constant.
fn exec_compiler_with_timeout(cmd string) CompilerResult {
	result_ch := chan CompilerResult{cap: 1}

	spawn fn [cmd, result_ch] () {
		res := os.execute(cmd)
		result_ch <- CompilerResult{
			output:    res.output
			exit_code: res.exit_code
			timed_out: false
		}
	}()

	select {
		r := <-result_ch {
			return r
		}
		30 * time.second {
			// Best-effort kill of orphaned V compiler processes.
			$if windows {
				os.system('taskkill /F /IM v.exe >nul 2>&1')
			} $else {
				os.system('pkill -9 -f "v -enable-globals" 2>/dev/null; pkill -9 -f "v vet" 2>/dev/null')
			}
			return CompilerResult{
				output:    ''
				exit_code: -1
				timed_out: true
			}
		}
	}
	return CompilerResult{} // unreachable
}
