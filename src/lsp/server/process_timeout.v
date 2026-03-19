module server

import os
import time

// ProcessResult holds the stdout, stderr, and exit code from a timed process run.
pub struct ProcessResult {
pub:
	output    string
	stderr    string
	exit_code int
	timed_out bool
}

// exec_with_timeout runs `cmd` with a hard deadline of `timeout_ns` nanoseconds.
// If the process does not exit before the deadline, it is killed and
// `timed_out` is set to true in the returned result.
//
// Implementation: a goroutine runs the process and sends the result on a
// channel; the caller blocks on a select with a timeout arm.  If the timeout
// fires, the spawned process is killed by name via os.system (cross-platform),
// and the function returns immediately with timed_out = true.
//
// NOTE: V's `select` timeout arm requires a compile-time integer literal, so
// callers must pass a constant nanosecond value rather than a time.Duration
// variable.  Use the helpers below instead of calling this directly.
fn exec_with_timeout_30s(cmd string) ProcessResult {
	result_ch := chan ProcessResult{cap: 1}

	spawn fn [cmd, result_ch] () {
		res := os.execute(cmd)
		result_ch <- ProcessResult{
			output:    res.output
			stderr:    ''
			exit_code: res.exit_code
			timed_out: false
		}
	}()

	select {
		r := <-result_ch {
			return r
		}
		30 * time.second {
			// Timed out — best-effort: kill any leftover v.exe / v processes
			// by name using the OS task-killer.  This handles orphans regardless
			// of whether we still hold a handle to the process.
			$if windows {
				os.system('taskkill /F /IM v.exe >nul 2>&1')
			} $else {
				os.system('pkill -9 -f "v -enable-globals" 2>/dev/null; pkill -9 -f "v vet" 2>/dev/null')
			}
			return ProcessResult{
				output:    ''
				stderr:    'velvet: compiler process timed out and was killed'
				exit_code: -1
				timed_out: true
			}
		}
	}
	return ProcessResult{} // unreachable
}

// exec_with_timeout_15s is the same as exec_with_timeout_30s but with a
// 15-second deadline, used for `v fmt`.
fn exec_with_timeout_15s(cmd string) ProcessResult {
	result_ch := chan ProcessResult{cap: 1}

	spawn fn [cmd, result_ch] () {
		res := os.execute(cmd)
		result_ch <- ProcessResult{
			output:    res.output
			stderr:    ''
			exit_code: res.exit_code
			timed_out: false
		}
	}()

	select {
		r := <-result_ch {
			return r
		}
		15 * time.second {
			$if windows {
				os.system('taskkill /F /IM v.exe >nul 2>&1')
			} $else {
				os.system('pkill -9 -f "v fmt" 2>/dev/null')
			}
			return ProcessResult{
				output:    ''
				stderr:    'velvet: v fmt timed out and was killed'
				exit_code: -1
				timed_out: true
			}
		}
	}
	return ProcessResult{} // unreachable
}
