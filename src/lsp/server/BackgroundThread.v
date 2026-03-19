module server

import time
import core.loglib

type Task = fn ()

enum BackgroundThreadState {
	stopped
	running
}

// bg_task_timeout is the maximum wall-clock time a single background task is
// allowed to run before the watchdog considers the thread hung and restarts it.
// 60 seconds covers even the slowest full-project `v -check` on large
// codebases; anything beyond that is almost certainly a frozen v.exe.
const bg_task_timeout = 60 * time.second

// bg_watchdog_interval is how often the watchdog goroutine checks whether
// the current task has exceeded its deadline.
const bg_watchdog_interval = 5 * time.second

// BackgroundThread is a simple abstraction over a system thread.
// It accepts tasks and executes them in FIFO order.
//
// By executing tasks in a separate thread, we can perform long
// operations without blocking the main thread.
//
// A companion watchdog goroutine polls the task deadline at regular
// intervals.  If the running task exceeds `bg_task_timeout`, the watchdog
// stops the current thread and starts a fresh one so that diagnostics and
// other background work can continue flowing.
struct BackgroundThread {
	end_ch  chan bool
	task_ch chan Task = chan Task{cap: 20}
mut:
	state          BackgroundThreadState
	// task_started_at holds the monotonic nanosecond timestamp of when the
	// current task began executing, or 0 when the thread is idle.
	task_started_at i64
}

// start starts the background worker thread and the watchdog goroutine.
pub fn (mut b BackgroundThread) start() {
	b.state = .running
	b.task_started_at = 0
	b.spawn_worker()
	b.spawn_watchdog()
}

// spawn_worker launches the worker goroutine that drains task_ch.
fn (mut b BackgroundThread) spawn_worker() {
	spawn fn [mut b] () {
		for {
			select {
				task := <-b.task_ch {
					b.task_started_at = time.sys_mono_now()
					task()
					b.task_started_at = 0
				}
				_ := <-b.end_ch {
					b.task_started_at = 0
					return
				}
				100 * time.second {
					// keep-alive: nothing to do
				}
			}
		}
	}()
}

// spawn_watchdog launches the watchdog goroutine that monitors the worker.
// If the worker has been executing a single task for longer than
// `bg_task_timeout`, the watchdog stops the stale thread and restarts it.
fn (mut b BackgroundThread) spawn_watchdog() {
	spawn fn [mut b] () {
		for {
			time.sleep(bg_watchdog_interval)

			// Stop watching once the thread has been administratively stopped.
			if b.state == .stopped {
				return
			}

			started := b.task_started_at
			if started == 0 {
				// Thread is idle — nothing to do.
				continue
			}

			elapsed := time.Duration(time.sys_mono_now() - started)
			if elapsed <= bg_task_timeout {
				continue
			}

			loglib.with_fields({
				'elapsed': elapsed.str()
				'timeout': bg_task_timeout.str()
			}).warn('velvet: background task exceeded deadline; restarting worker thread')

			// Signal the stale worker to stop (best-effort; it may be
			// blocked inside a subprocess, which is fine — the send is
			// non-blocking because end_ch is unbuffered).
			select {
				b.end_ch <- true {}
				else {}
			}

			// Reset the timestamp so we do not immediately re-trigger.
			b.task_started_at = 0

			// Spawn a fresh worker.
			b.spawn_worker()
		}
	}()
}

// stop stops the background thread.
pub fn (b &BackgroundThread) stop() {
	if b.state == .stopped {
		loglib.warn('Cannot end stopped background thread')
		return
	}

	b.end_ch <- true
}

// queue queues a task to a background thread.
// Tasks will be executed in FIFO order.
pub fn (b &BackgroundThread) queue(cb fn ()) {
	if b.state == .stopped {
		loglib.warn('Cannot queue task to stopped background thread')
		return
	}

	b.task_ch <- cb
}
