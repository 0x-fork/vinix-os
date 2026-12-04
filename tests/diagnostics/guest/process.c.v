// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import json2
import os

#include <pthread.h>
#include <signal.h>
#include <sys/prctl.h>
#include <sys/syscall.h>

struct C.pthread_t {}

fn C.pipe(&i32) int
fn C.kill(int, int) int
fn C.usleep(u32) int
fn C.prctl(int, ...) int
fn C.syscall(i64, ...) i64
fn C.pthread_create(&C.pthread_t, voidptr, fn (voidptr) voidptr, voidptr) int
fn C.pthread_join(C.pthread_t, voidptr) int

struct ObservedTask {
	version        int
	pid            int
	tid            int
	threads        int
	state          string
	syscall_number ?int
}

struct ObservedThreadInventory {
	version int @[required]
	pid     int @[required]
	threads []ObservedThreadMember @[required]
}

struct ObservedThreadMember {
	tid            int @[required]
	state          string @[required]
	syscall_number ?int
}

struct ObservedThreadSummary {
	version                               int @[required]
	samples                               int @[required]
	thread_count                          int @[required]
	states                                ObservedThreadCounts @[required]
	threads_with_repeated_sleeping_syscall int @[required]
	longest_sleeping_syscall_run           int @[required]
}

struct ObservedThreadCounts {
	running  int @[required]
	sleeping int @[required]
	stopped  int @[required]
	zombie   int @[required]
}

struct ObservedSeries {
	version int
	samples []TimedObservation
}

struct TimedObservation {
	elapsed_ms i64
	task       ObservedTask
	stack      ?ObservedStack
}

struct ObservedStack {
	version int
	pid     int
	tid     int
	status  string
	frames  []string
}

struct Reader {
	gate  int
	ready int
}

fn observed_wait(reader Reader) int {
	tid := i32(C.syscall(C.SYS_gettid))
	if C.write(reader.ready, &tid, sizeof(tid)) != sizeof(tid) { return -1 }
	mut value := u8(0)
	// Use fixed trailing syscall arguments to ensure that the raw registers
	// observable in procfs never make their way into the report.
	if C.syscall(C.SYS_read, i64(reader.gate), &value, u64(1), u64(0x1133557799bbddff),
		u64(0x31415161718191a1), u64(0x1246620042668246)) != 1 {
		return -1
	}
	return int(value)
}

fn observed_thread(context voidptr) voidptr {
	reader := unsafe { *(&Reader(context)) }
	if observed_wait(reader) != `x` { C._exit(2) }
	return unsafe { nil }
}

fn awaiting_tid(fd int) !int {
	mut tid := i32(0)
	if C.read(fd, &tid, sizeof(tid)) != sizeof(tid) || tid <= 0 {
		return error('worker failed to report its TID')
	}
	return int(tid)
}

fn release_wait(fd int, value u8) ! {
	byte := value
	if C.write(fd, &byte, 1) != 1 { return error('could not release worker') }
}

fn require_wait_report(executable string, pid int, tid int, threads int, args []string) ! {
	for _ in 0 .. 12 {
		result := run(executable, args)
		if result.exit_code != 0 { return error('task snapshot failed: ${result.output}') }
		if result.output.contains('0x') || result.output.contains('private-task') {
			return error('raw task data reached the snapshot')
		}
		view := json2.decode[ObservedTask](result.output)!
		if view.version != 1 || view.pid != pid || view.tid != tid || view.threads != threads {
			return error('snapshot returned the wrong task')
		}
		if view.state == 'sleeping' {
			number := view.syscall_number or { return error('sleeping worker has no syscall number') }
			if number == C.SYS_read { return }
			return error('snapshot returned the wrong waiting syscall')
		}
		C.usleep(1000)
	}
	return error('worker never reported a sleeping state')
}

fn require_observation(executable string, pid int, tid int, threads int, args []string) ! {
	with_stack := args.contains('--stack')
	expected := if with_stack { kernel_stack_frames(pid, tid, args.contains('--thread'))! } else { []string{} }
	result := run(executable, args)
	if result.exit_code != 0 { return error('task observation failed: ${result.output}') }
	series := json2.decode[ObservedSeries](result.output)!
	if series.version != 1 || series.samples.len != 2 || result.output.contains('private-task')
		|| result.output.contains('1133557799bbddff') {
		return error('observation did not return exactly two private snapshots')
	}
	if !with_stack && (result.output.contains('0x') || result.output.contains('"stack"')) {
		return error('observation without --stack exposed a stack report')
	}
	first, last := series.samples[0], series.samples[1]
	if first.elapsed_ms < 0 || last.elapsed_ms - first.elapsed_ms < 900 {
		return error('observation snapshots did not span the requested interval')
	}
	for sample in series.samples {
		number := sample.task.syscall_number or { return error('waiting sample has no syscall') }
		if sample.task.pid != pid || sample.task.tid != tid || sample.task.threads != threads
			|| sample.task.state != 'sleeping' || number != C.SYS_read {
			return error('observation reported the wrong task or syscall')
		}
		if with_stack {
			stack := sample.stack or { return error('observation did not include the requested stack') }
			check_stack_report(stack, pid, tid, expected)!
		}
	}
}

fn wait_for_diagnostics_sleep(mut child os.Process) ! {
	path := '/proc/${child.pid}/syscall'
	for _ in 0 .. 250 {
		if !child.is_alive() { break }
		call := os.read_file(path) or { '' }
		number := call.all_before(' ').int()
		if number == C.SYS_nanosleep || number == C.SYS_clock_nanosleep { return }
		C.usleep(4_000)
	}
	return error('diagnostics command never slept after its first snapshot')
}

fn start_observer(args []string) os.Process {
	mut observer := os.new_process(program)
	observer.set_redirect_stdio()
	observer.set_args(args)
	observer.run()
	return observer
}

fn close_observer(mut observer os.Process) {
	if observer.is_alive() { observer.signal_term(); observer.wait() }
	observer.close()
}

fn require_revoked_observation(mut observer os.Process) ! {
	observer.wait()
	if observer.code != 1 || observer.stdout_slurp() != ''
		|| !observer.stderr_slurp().contains('permission denied') {
		return error('observation published results after inspection permission was revoked')
	}
}

fn revoke_during_observation(pid int, gate int, ready int) ! {
	mut observer := start_observer(['observe', pid.str(), '3', '--stack'])
	defer {
		close_observer(mut observer)
	}
	mut aggregate := start_observer(['observe-summary', pid.str(), '3'])
	defer {
		close_observer(mut aggregate)
	}
	mut threads := start_observer(['observe-threads-summary', pid.str(), '3'])
	defer { close_observer(mut threads) }
	mut sampler := start_observer(['process-io-delta-json', pid.str(), '3'])
	defer { close_observer(mut sampler) }
	mut fault_sampler := start_observer(['process-page-faults-delta-json', pid.str(), '3'])
	defer { close_observer(mut fault_sampler) }
	mut cpu_sampler := start_observer(['process-cpu-delta-json', pid.str(), '3'])
	defer { close_observer(mut cpu_sampler) }
	mut resident_sampler := start_observer(['process-resident-delta-json', pid.str(), '3'])
	defer { close_observer(mut resident_sampler) }
	wait_for_diagnostics_sleep(mut observer)!
	wait_for_diagnostics_sleep(mut aggregate)!
	wait_for_diagnostics_sleep(mut threads)!
	wait_for_diagnostics_sleep(mut sampler)!
	wait_for_diagnostics_sleep(mut fault_sampler)!
	wait_for_diagnostics_sleep(mut cpu_sampler)!
	wait_for_diagnostics_sleep(mut resident_sampler)!
	release_wait(gate, `d`)!
	awaiting_tid(ready)!
	require_revoked_observation(mut observer)!
	require_revoked_observation(mut aggregate)!
	require_revoked_observation(mut threads)!
	require_revoked_observation(mut sampler)!
	require_revoked_observation(mut fault_sampler)!
	require_revoked_observation(mut cpu_sampler)!
	require_revoked_observation(mut resident_sampler)!
}

fn require_observation_summary(executable string, args []string, sleeping bool) ! {
	result := run(executable, args)
	expected := if sleeping {
		'{"version":1,"samples":2,"states":{"running":0,"sleeping":2,"stopped":0,"zombie":0},"longest_sleeping_syscall_run":2}'
	} else {
		'{"version":1,"samples":2,"states":{"running":0,"sleeping":0,"stopped":2,"zombie":0},"longest_sleeping_syscall_run":0}'
	}
	if result.exit_code != 0 || result.output != expected + '\n' {
		return error('unexpected count-only observation for the selected task: ${result.output}')
	}
}

fn kernel_stack_frames(pid int, tid int, threaded bool) ![]string {
	path := if threaded { '/proc/${pid}/task/${tid}/user_stack' } else { '/proc/${pid}/user_stack' }
	mut sample := [305]u8{}
	fd := C.open(&char(path.str), C.O_RDONLY | C.O_CLOEXEC, 0)
	if fd < 0 { return error('could not open the kernel stack sample') }
	defer { C.close(fd) }
	count := unsafe { C.read(fd, &sample[0], u32(sample.len)) }
	if count < 5 || count >= sample.len { return error('missing kernel stack sample') }
	expected := unsafe { tos(&sample[0], int(count)) }.split_into_lines()
	if !expected[0].starts_with('0x') { return error('blocked worker had no saved instruction address') }
	return expected
}

fn check_stack_report(stack ObservedStack, pid int, tid int, frames []string) ! {
	if stack.version != 1 || stack.pid != pid || stack.tid != tid || stack.status != 'sampled'
		|| stack.frames != frames || stack.frames.len > 16 {
		return error('stack report did not match the bounded kernel frame list')
	}
}

fn require_stack_report(executable string, pid int, tid int, args []string) ! {
	expected := kernel_stack_frames(pid, tid, args.contains('--thread'))!
	result := run(executable, args)
	if result.exit_code != 0 { return error('task stack command failed') }
	stack := json2.decode[ObservedStack](result.output)!
	check_stack_report(stack, pid, tid, expected)!
	if result.output.contains('private-task') || result.output.contains('1133557799bbddff') {
		return error('stack report exposed raw task data')
	}
}

fn check_denied(executable string, args []string) ! {
	result := run(executable, args)
	if result.exit_code != 1 || !result.output.contains('permission denied') || result.output.contains('"pid"') {
		return error('unauthorized snapshot was not rejected')
	}
}

fn check_no_process_counter_report(args []string) ! {
	mut child := start_observer(args)
	defer { close_observer(mut child) }
	child.wait()
	if child.code != 1 || child.stdout_slurp() != '' || child.stderr_slurp() == '' {
		return error('invalid or unavailable process counter request produced a report: ${args[0]}')
	}
}

fn inspect_own_process() ! {
	mut gate := [2]i32{}
	mut ready := [2]i32{}
	if C.pipe(&gate[0]) != 0 || C.pipe(&ready[0]) != 0 {
		return error('could not open worker pipes')
	}
	pid := C.fork()
	if pid == 0 {
		C.close(gate[1])
		C.close(ready[0])
		reader := Reader{gate[0], ready[1]}
		prepare_worker_io() or { C._exit(2) }
		if C.prctl(C.PR_SET_NAME, c'private-task', 0, 0, 0) != 0 { C._exit(2) }
		mut command := observed_wait(reader)
		if command == `i` {
			prepare_worker_io() or { C._exit(2) }
			command = observed_wait(reader)
		}
		if command == `f` {
			touch_process_fault_pages() or { C._exit(2) }
			command = observed_wait(reader)
		}
		if command == `c` {
			run_process_cpu_workload() or { C._exit(2) }
			command = observed_wait(reader)
		}
		if command == `m` {
			command = run_resident_workload(reader) or {
				C._exit(2)
				-1
			}
		}
		if command != `d` || C.prctl(C.PR_SET_DUMPABLE, 0, 0, 0, 0) != 0 || observed_wait(reader) != `x` {
			C._exit(2)
		}
		C._exit(0)
	}
	C.close(gate[0])
	C.close(ready[1])
	defer {
		C.close(gate[1])
		C.close(ready[0])
	}
	if pid < 0 { return error('could not start task fixture') }
	mut status := 0
	mut reaped := false
	defer {
		if !reaped {
			C.kill(pid, C.SIGKILL)
			C.waitpid(pid, &status, 0)
		}
	}
	args := ['inspect', pid.str()]
	stack_args := ['stack', pid.str()]
	if awaiting_tid(ready[0])! != pid { return error('wrong worker PID') }
	require_wait_report('/usr/bin/vinix-admin', pid, pid, 1, ['diagnostics', ...args])!
	io_args := ['process-io-json', pid.str()]
	admin_io := require_process_io('/usr/bin/vinix-admin', pid, ['diagnostics', ...io_args])!
	direct_io := require_process_io(program, pid, io_args)!
	if admin_io != direct_io || direct_io.logical_read_bytes < u64(process_io_payload.len)
		|| direct_io.logical_write_bytes < u64(process_io_payload.len) || direct_io.network_sent_bytes != ?u64(0) {
		return error('live worker I/O did not match between command paths')
	}
	inspect_worker_io_delta(pid, gate[1], ready[0])!
	inspect_worker_page_faults(pid, gate[1], ready[0])!
	inspect_worker_cpu(pid, gate[1], ready[0])!
	inspect_worker_resident(pid, gate[1], ready[0])!
	require_stack_report('/usr/bin/vinix-admin', pid, pid, ['diagnostics', ...stack_args])!
	require_observation('/usr/bin/vinix-admin', pid, pid, 1, ['diagnostics', 'observe', pid.str(), '1'])!
	require_observation(program, pid, pid, 1, ['observe', pid.str(), '1', '--stack'])!
	require_observation_summary('/usr/bin/vinix-admin', ['diagnostics', 'observe-summary', pid.str(),
		'1'], true)!
	if C.kill(pid, C.SIGSTOP) != 0 || C.waitpid(pid, &status, C.WUNTRACED) != pid {
		return error('could not stop worker')
	}
	stopped := run(program, args)
	if stopped.exit_code != 0 || json2.decode[ObservedTask](stopped.output)!.state != 'stopped' {
		return error('snapshot missed a stopped worker')
	}
	require_observation_summary(program, ['observe-summary', pid.str(), '1'], false)!
	if C.kill(pid, C.SIGCONT) != 0 { return error('could not resume worker') }
	revoke_during_observation(pid, gate[1], ready[0])!
	check_denied(program, args)!
	check_denied(program, io_args)!
	check_denied(program, ['process-page-faults-json', pid.str()])!
	check_denied(program, ['process-cpu-json', pid.str()])!
	check_denied(program, ['process-resident-json', pid.str()])!
	check_denied(program, stack_args)!
	check_denied(program, ['observe', pid.str(), '1'])!
	check_denied(program, ['observe-summary', pid.str(), '1'])!
	release_wait(gate[1], `x`)!
	reaped = C.waitpid(pid, &status, 0) == pid
	if !reaped || status != 0 { return error('worker exited unexpectedly') }
	gone := run(program, args)
	if gone.exit_code != 1 || gone.output.contains('"pid"') {
		return error('exited task produced a snapshot')
	}
	gone_io := run(program, io_args)
	if gone_io.exit_code != 1 || gone_io.output.contains('"pid"') {
		return error('exited process produced I/O counters')
	}
	check_no_process_counter_report(['process-page-faults-json', pid.str()])!
	check_no_process_counter_report(['process-cpu-json', pid.str()])!
	check_no_process_counter_report(['process-resident-json', pid.str()])!
	gone_stack := run(program, stack_args)
	if gone_stack.exit_code != 1 || gone_stack.output.contains('"frames"') {
		return error('exited task produced a stack report')
	}
}

fn require_thread_inventory(executable string, args []string, pid int, worker_tid int) ! {
	result := run(executable, args)
	if result.exit_code != 0 { return error('thread inventory failed: ${result.output}') }
	view := json2.decode[ObservedThreadInventory](result.output, strict: true)!
	expected_count := if worker_tid == 0 { 1 } else { 2 }
	if view.version != 1 || view.pid != pid || view.threads.len != expected_count {
		return error('thread inventory has a wrong version, process or size: ${result.output}')
	}
	if worker_tid != 0 {
		mut expected := [pid, worker_tid]
		expected.sort()
		if view.threads.map(it.tid) != expected {
			return error('thread inventory did not report both numeric thread IDs in order')
		}
		worker := if view.threads[0].tid == worker_tid { view.threads[0] } else { view.threads[1] }
		if worker.state != 'sleeping' || worker.syscall_number != ?int(C.SYS_read) {
			return error('thread inventory did not report the waiting worker: ${result.output}')
		}
	} else if view.threads[0].tid != pid {
		return error('thread inventory retained a joined worker')
	}
}

fn require_thread_observation(executable string, args []string) ! {
	result := run(executable, args)
	if result.exit_code != 0 { return error('thread observation failed: ${result.output}') }
	view := json2.decode[ObservedThreadSummary](result.output, strict: true)!
	states := view.states
	if view.version != 1 || view.samples != 2 || view.thread_count != 2
		|| states.running + states.sleeping + states.stopped + states.zombie != 4
		|| states.sleeping < 2 || view.threads_with_repeated_sleeping_syscall !in [1, 2]!
		|| view.longest_sleeping_syscall_run != 2 {
		return error('thread observation did not count the repeated worker wait: ${result.output}')
	}
}

fn check_no_thread_report(args []string) ! {
	result := run(program, args)
	if result.exit_code != 1 || result.output.contains('"version"') {
		return error('thread inspection did not refuse an invalid request: ${result.output}')
	}
}

fn check_thread_inventory_bind_mount(pid int, tid int) ! {
	source := '/proc/${pid}/syscall'
	destination := '/proc/${pid}/task/${tid}/syscall'
	if C.mount(source.str, destination.str, unsafe { nil }, u64(C.MS_BIND), unsafe { nil }) != 0 {
		return error('could not bind the thread syscall fixture: errno ${C.errno}')
	}
	defer { C.umount2(destination.str, 0) }
	check_no_thread_report(['process-threads-json', pid.str()])!
	check_no_thread_report(['observe-threads-summary', pid.str(), '1'])!
}

fn inspect_own_thread() ! {
	mut gate := [2]i32{}
	mut ready := [2]i32{}
	if C.pipe(&gate[0]) != 0 || C.pipe(&ready[0]) != 0 {
		return error('could not open thread pipes')
	}
	mut worker := C.pthread_t{}
	reader := Reader{gate[0], ready[1]}
	if C.pthread_create(&worker, unsafe { nil }, observed_thread, unsafe { &reader }) != 0 {
		return error('could not start task thread')
	}
	mut released := false
	defer {
		if !released {
			byte := u8(`x`)
			C.write(gate[1], &byte, 1)
			C.pthread_join(worker, unsafe { nil })
		}
		for fd in [gate[0], gate[1], ready[0], ready[1]]! { C.close(fd) }
	}
	pid := int(C.getpid())
	tid := awaiting_tid(ready[0])!
	if tid == pid { return error('worker has no separate task identity') }
	require_wait_report(program, pid, tid, 2, ['inspect', pid.str(), '--thread', tid.str()])!
	require_thread_inventory(program, ['process-threads-json', pid.str()], pid, tid)!
	require_thread_inventory(admin_program, ['diagnostics', 'process-threads-json', pid.str()], pid, tid)!
	if C.getuid() == 0 { check_thread_inventory_bind_mount(pid, tid)! }
	require_stack_report(program, pid, tid, ['stack', pid.str(), '--thread', tid.str()])!
	require_observation(program, pid, tid, 2, ['observe', pid.str(), '--thread', tid.str(), '1', '--stack'])!
	require_observation_summary(program, ['observe-summary', pid.str(), '--thread', tid.str(), '1'], true)!
	if C.getuid() == 0 {
		require_thread_observation(program, ['observe-threads-summary', pid.str(), '1'])!
	} else {
		require_thread_observation(admin_program, ['diagnostics', 'observe-threads-summary', pid.str(), '1'])!
	}
	mut observer := start_observer(['observe-threads-summary', pid.str(), '2'])
	defer { close_observer(mut observer) }
	wait_for_diagnostics_sleep(mut observer)!
	release_wait(gate[1], `x`)!
	released = true
	if C.pthread_join(worker, unsafe { nil }) != 0 { return error('could not join observed thread') }
	observer.wait()
	if observer.code != 1 || observer.stdout_slurp() != '' {
		return error('thread observation printed a report after its worker exited')
	}
	require_thread_inventory(program, ['process-threads-json', pid.str()], pid, 0)!
}

fn ordinary_process_inspection(foreign int, foreign_crash int) !int {
	if C.setgid(1000) != 0 || C.setuid(1000) != 0 || C.getuid() != 1000
		|| C.prctl(C.PR_SET_DUMPABLE, 1, 0, 0, 0) != 0 {
		return error('could not prepare an ordinary inspection account')
	}
	admin := '/usr/bin/vinix-admin'
	help := run(admin, ['help', 'diagnostics'])
	if help.exit_code != 0 || !help.output.contains('diagnostics inspect PID')
		|| !help.output.contains('diagnostics process-threads-json PID')
		|| !help.output.contains('diagnostics process-io-json PID')
		|| !help.output.contains('diagnostics process-io-delta-json PID SECONDS')
		|| !help.output.contains('diagnostics process-page-faults-json PID')
		|| !help.output.contains('diagnostics process-page-faults-delta-json PID SECONDS')
		|| !help.output.contains('diagnostics process-cpu-json PID')
		|| !help.output.contains('diagnostics process-cpu-delta-json PID SECONDS')
		|| !help.output.contains('diagnostics process-resident-json PID')
		|| !help.output.contains('diagnostics process-resident-delta-json PID SECONDS')
		|| !help.output.contains('diagnostics observe PID SECONDS') || !help.output.contains('diagnostics stack PID')
		|| !help.output.contains('diagnostics observe-summary PID SECONDS')
		|| !help.output.contains('diagnostics observe-threads-summary PID SECONDS')
		|| !help.output.contains('diagnostics follow SECONDS') || !help.output.contains('diagnostics export-crashes')
		|| !help.output.contains('diagnostics failures') || !help.output.contains('diagnostics export-failures') {
		return error('administrative help does not list task inspection')
	}
	os.setenv('HOME', private_home, true)
	require_crash_export(run(program, ['export-crashes']), 0)!
	initial_failures := failure_summary(run(program, ['export-failures']))!
	if initial_failures.nonzero_exits != 0 || initial_failures.signal_deaths.len != 0 {
		return error('ordinary failure export exposed earlier privileged process exits')
	}
	before := run(program, ['export'])
	if before.exit_code != 0 { return error('could not read initial diagnostics summary') }
	check_denied(admin, ['diagnostics', 'inspect', '1'])!
	check_denied(admin, ['diagnostics', 'process-threads-json', '1'])!
	check_denied(admin, ['diagnostics', 'process-io-json', '1'])!
	check_denied(admin, ['diagnostics', 'process-io-delta-json', '1', '1'])!
	check_denied(admin, ['diagnostics', 'process-page-faults-json', '1'])!
	check_denied(admin, ['diagnostics', 'process-page-faults-delta-json', '1', '1'])!
	check_denied(admin, ['diagnostics', 'process-cpu-json', '1'])!
	check_denied(admin, ['diagnostics', 'process-cpu-delta-json', '1', '1'])!
	check_denied(admin, ['diagnostics', 'process-resident-json', '1'])!
	check_denied(admin, ['diagnostics', 'process-resident-delta-json', '1', '1'])!
	check_denied(admin, ['diagnostics', 'stack', '1'])!
	check_denied(admin, ['diagnostics', 'observe', '1', '1'])!
	check_denied(admin, ['diagnostics', 'observe-summary', '1', '1'])!
	check_denied(admin, ['diagnostics', 'observe-threads-summary', '1', '1'])!
	check_denied(program, ['observe', '1', '1', '--stack'])!
	check_denied(program, ['observe-summary', '1', '1'])!
	inspect_own_process()!
	inspect_own_thread()!
	inspect_failures(foreign)!
	frames := inspect_crashes(foreign_crash)!
	invalid := run(program, ['inspect', '1/../2'])
	if invalid.exit_code != 1 || !invalid.output.contains('positive 32-bit integers') {
		return error('invalid PID was not rejected')
	}
	for bad_args in [['process-io-json', '1/../2'], ['process-io-json', '1', '--thread', '1']] {
		bad := run(program, bad_args)
		if bad.exit_code != 1 || bad.output.contains('"pid"') {
			return error('process I/O accepted invalid arguments')
		}
	}
	for bad_args in [['process-threads-json', '1/../2'], ['process-threads-json', '0'],
		['process-threads-json', '1', '--system'], ['observe-threads-summary', '1', '11'],
		['observe-threads-summary', '1', '1', '--system']] {
		check_no_thread_report(bad_args)!
	}
	for bad_cpu_args in [['process-cpu-json', '0'], ['process-cpu-json', '1/../2'],
		['process-cpu-delta-json', os.getpid().str(), '0'], ['process-cpu-delta-json', os.getpid().str(), '11']] {
		check_no_process_counter_report(bad_cpu_args)!
	}
	for bad_resident_args in [['process-resident-json', '1/../2'],
		['process-resident-delta-json', os.getpid().str(), '0'], ['process-resident-delta-json', os.getpid().str(), '11']] {
		check_no_process_counter_report(bad_resident_args)!
	}
	after := run(program, ['export'])
	if before != after { return error('task stack collection changed the aggregate journal') }
	return frames
}

fn test_process_guest() ! {
	os.chown(private_home, 1000, 1000)!
	self := int(C.getpid())
	require_process_io('/usr/bin/vinix-admin', self, ['diagnostics', 'process-io-json', self.str()])!
	decode_resident_memory(run(admin_program, ['diagnostics', 'process-resident-json', self.str()]), self)!
	check_page_fault_bind_mount(self)!
	inspect_own_thread()!
	foreign := reaped_exit(29, true)!
	foreign_crash := reaped_crash(true, true)!
	private_crash := reaped_crash(false, true)!
	system := run(program, ['crashes'])
	crashes := json2.decode[ObservedCrashes](system.output)!
	if system.exit_code != 0 || crashes.crashes.len != 1 || crashes.crashes[0].pid != foreign_crash
		|| crashes.crashes[0].pid == private_crash {
		return error('retained crash eligibility differs for privileged reader')
	}
	require_crash_export(run(program, ['export-crashes']), crash_signal())!
	privileged_failures := failure_summary(run(program, ['export-failures']))!
	if privileged_failures.nonzero_exits < 1 || privileged_failures.deaths(crash_signal()) < 1 {
		return error('root failure export omitted privileged process exits')
	}
	mut summary := [2]i32{}
	if C.pipe(&summary[0]) != 0 { return error('could not open inspection summary pipe') }
	pid := C.fork()
	if pid == 0 {
		C.close(summary[0])
		frames := ordinary_process_inspection(foreign, foreign_crash) or {
			report(err.msg())
			C._exit(1)
			return err
		}
		wrote := C.write(summary[1], &frames, sizeof(frames)) == sizeof(frames)
		C._exit(if wrote { 0 } else { 1 })
	}
	C.close(summary[1])
	defer { C.close(summary[0]) }
	mut status := 0
	if pid < 0 || C.waitpid(pid, &status, 0) != pid || status != 0 {
		return error('ordinary task inspection checks failed')
	}
	mut frames := 0
	if C.read(summary[0], &frames, sizeof(frames)) != sizeof(frames) || frames !in 1 .. 17 {
		return error('ordinary inspection worker did not return its crash count')
	}
	report('HWTEST OBSERVATION SUMMARY PASS task state counts and no output after access revocation')
	report('HWTEST PROCESS IO PASS kernel counters with caller scope and live identity')
	report('HWTEST PROCESS IO DELTA PASS new file I/O isolated and revoked output withheld')
	report('HWTEST PROCESS PAGE FAULTS PASS minor fault interval matched procfs and foreign, exited, revoked and substituted targets were refused')
	report('HWTEST PROCESS CPU PASS user and system interval matched procfs and protected inspection')
	report('HWTEST PROCESS RESIDENT PASS procfs snapshots, growth, release, idle and access checks')
	report('HWTEST PROCESS THREAD INVENTORY PASS verified worker state, join, caller scope and mount substitution')
	report('HWTEST PROCESS THREAD OBSERVATION PASS repeated waits and caller, membership and mount checks')
	report('HWTEST EXIT EXPORT PASS counts-only current-boot output with UID filtering and inclusive uptime bounds')
	report('HWTEST OBSERVE STACK PASS process-and-thread frames matched procfs and no partial report after revocation')
	report('HWTEST CRASH STACK PASS frames=${frames} signal=${crash_signal()}')
	report('HWTEST CRASH EXPORT PASS counts-only report with caller scope and inclusive uptime bounds')
}
