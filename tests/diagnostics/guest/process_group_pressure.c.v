// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.activitygroupio
import json2
import os

#include <sys/mount.h>
#include <sys/syscall.h>

struct ObservedGroupPressure {
	version   int @[required]
	pid       int @[required]
	cgroup    string @[required]
	status    string @[required]
	waited_ms u64 @[required]
	initial   activitygroupio.PressureNotice @[required]
	update    ?activitygroupio.PressureNotice
}

struct GroupPressureUpdate {
	elapsed_ms u64 @[required]
	snapshot   activitygroupio.PressureNotice @[required]
}

struct GroupPressureObservation {
	version    int @[required]
	pid        int @[required]
	cgroup     string @[required]
	resource   ?string
	status     string @[required]
	elapsed_ms u64 @[required]
	initial    activitygroupio.PressureNotice @[required]
	updates    []GroupPressureUpdate @[required]
}

struct GroupPressureCounts {
	version        int @[required]
	status         string @[required]
	update_count   int @[required]
	memory_updates int @[required]
	swap_updates   int @[required]
	cpu_updates    int @[required]
	io_updates     int @[required]
	task_updates   int @[required]
}

fn wait_for_group_poll(mut observer os.Process) ! {
	path := '/proc/${observer.pid}/syscall'
	for _ in 0 .. 500 {
		if !observer.is_alive() { break }
		call := os.read_file(path) or { '' }
		number := call.all_before(' ').int()
		if number == C.SYS_ppoll { return }
		$if amd64 {
			if number == C.SYS_poll { return }
		}
		C.usleep(4_000)
	}
	return error('process group pressure observer did not enter poll')
}

fn require_group_pressure(result os.Result, pid int, limit u64) !ObservedGroupPressure {
	if result.exit_code != 0 { return error('group pressure wait failed: ${result.output}') }
	view := json2.decode[ObservedGroupPressure](result.output, strict: true)!
	if view.version != 1 || view.pid != pid || view.cgroup != '/batch' || view.initial.generation == 0
		|| view.initial.task_limit != ?u64(limit) || view.initial.pressure.summary == none {
		return error('incomplete group pressure report: ${result.output}')
	}
	return view
}

fn check_group_pressure_notification(target int) ! {
	mut observer := start_observer(['wait-process-group-pressure', target.str(), '5'])
	defer { close_observer(mut observer) }
	wait_for_group_poll(mut observer)!
	group_control(report_batch + '/pids.max', '31')!
	observer.wait()
	view := require_group_pressure(os.Result{exit_code: observer.code,
		output: observer.stdout_slurp() + observer.stderr_slurp()}, target, 32)!
	updated := view.update or { return error('group pressure change did not produce a snapshot') }
	if view.status != 'changed' || updated.generation <= view.initial.generation
		|| updated.task_limit != ?u64(31) || updated.pressure.summary == none {
		return error('group pressure change lost the updated task limit')
	}
}

fn check_group_pressure_move(target int) ! {
	mut observer := start_observer(['wait-process-group-pressure', target.str(), '5'])
	defer { close_observer(mut observer) }
	wait_for_group_poll(mut observer)!
	group_control(report_batch + '/nested/cgroup.procs', target.str())!
	group_control(report_batch + '/pids.max', '30')!
	observer.wait()
	if observer.code == 0 || observer.stdout_slurp() != '' || !observer.stderr_slurp().contains('changed cgroup') {
		return error('group pressure wait published after the target moved')
	}
	group_control(report_batch + '/cgroup.procs', target.str())!
}

fn require_pressure_observation(result os.Result, target int, initial_limit u64) !GroupPressureObservation {
	if result.exit_code != 0 { return error('group pressure observation failed: ${result.output}') }
	view := json2.decode[GroupPressureObservation](result.output, strict: true)!
	if view.version != 1 || view.pid != target || view.cgroup != '/batch'
		|| view.initial.task_limit != ?u64(initial_limit) || view.initial.generation == 0 {
		return error('group pressure observation did not identify the original group')
	}
	mut generation := view.initial.generation
	mut elapsed_ms := u64(0)
	for update in view.updates {
		if update.snapshot.generation <= generation || update.elapsed_ms < elapsed_ms
			|| update.elapsed_ms > view.elapsed_ms {
			return error('group pressure observation contained an out-of-order update')
		}
		generation = update.snapshot.generation
		elapsed_ms = update.elapsed_ms
	}
	return view
}

fn require_pressure_counts(result os.Result, status string, updates int, memory int, tasks int) ! {
	if result.exit_code != 0 { return error('group pressure export failed: ${result.output}') }
	view := json2.decode[GroupPressureCounts](result.output, strict: true)!
	if view != GroupPressureCounts{1, status, updates, memory, 0, 0, 0, tasks} {
		return error('unexpected group pressure counts: ${result.output}')
	}
	// The shareable output must contain exactly the count schema.
	fields := json2.decode[map[string]json2.Any](result.output)!
	if fields.len != 8 { return error('group pressure export contains extra fields') }
}

fn check_group_pressure_observation(target int) ! {
	mut observer := start_observer(['observe-process-group-pressure', target.str(), '12', '2'])
	defer { close_observer(mut observer) }
	wait_for_group_poll(mut observer)!
	for limit in [31, 32, 33, 34] {
		if !observer.is_alive() { break }
		group_control(report_batch + '/pids.max', limit.str())!
		C.usleep(1_250_000)
	}
	observer.wait()
	view := require_pressure_observation(os.Result{exit_code: observer.code,
		output: observer.stdout_slurp() + observer.stderr_slurp()}, target, 30)!
	if view.status != 'limit' || view.updates.len != 2 || view.elapsed_ms >= 12_000 {
		return error('group pressure observation did not stop at the update limit')
	}
	first := view.updates[0].snapshot.task_limit or { return error('first update lacked its task limit') }
	last := view.updates[1].snapshot.task_limit or { return error('second update lacked its task limit') }
	if first < 31 || last <= first || last > 34 {
		return error('group pressure observation lost the two controller changes')
	}
	group_control(report_batch + '/pids.max', '30')!

	mut quiet := start_observer(['observe-process-group-pressure', target.str(), '4', '2'])
	defer { close_observer(mut quiet) }
	mut counts := start_observer(['export-process-group-pressure', target.str(), '4', '2'])
	defer { close_observer(mut counts) }
	wait_for_group_poll(mut quiet)!
	wait_for_group_poll(mut counts)!
	group_control(report_batch + '/pids.max', '29')!
	quiet.wait()
	timed := require_pressure_observation(os.Result{exit_code: quiet.code,
		output: quiet.stdout_slurp() + quiet.stderr_slurp()}, target, 30)!
	if timed.status != 'timeout' || timed.elapsed_ms < 3900 || timed.updates.len != 1
		|| timed.updates[0].snapshot.task_limit != ?u64(29) {
		return error('group pressure observation lost its update while waiting for the deadline')
	}
	counts.wait()
	require_pressure_counts(os.Result{exit_code: counts.code,
		output: counts.stdout_slurp() + counts.stderr_slurp()}, 'timeout', 1, 0, 1)!
	group_control(report_batch + '/pids.max', '30')!
}

fn check_group_pressure_observation_move(target int) ! {
	mut observer := start_observer(['observe-process-group-pressure', target.str(), '6', '2'])
	defer { close_observer(mut observer) }
	mut counts := start_observer(['export-process-group-pressure', target.str(), '6', '2'])
	defer { close_observer(mut counts) }
	wait_for_group_poll(mut observer)!
	wait_for_group_poll(mut counts)!
	group_control(report_batch + '/pids.max', '29')!
	C.usleep(1_250_000)
	group_control(report_batch + '/nested/cgroup.procs', target.str())!
	group_control(report_batch + '/pids.max', '30')!
	observer.wait()
	if observer.code == 0 || observer.stdout_slurp() != '' || !observer.stderr_slurp().contains('changed cgroup') {
		return error('group pressure observation published a partial report after the target moved')
	}
	counts.wait()
	if counts.code == 0 || counts.stdout_slurp() != '' || !counts.stderr_slurp().contains('changed cgroup') {
		return error('group pressure export published partial counts after the target moved')
	}
	group_control(report_batch + '/cgroup.procs', target.str())!
}

fn check_group_pressure_resource_filter(target int) ! {
	mut memory := start_observer(['observe-process-group-pressure-for', target.str(), '8', '1', 'memory'])
	defer { close_observer(mut memory) }
	mut cpu := start_observer(['observe-process-group-pressure-for', target.str(), '5', '1', 'cpu'])
	defer { close_observer(mut cpu) }
	mut counts := start_observer(['export-process-group-pressure', target.str(), '8', '2'])
	defer { close_observer(mut counts) }
	wait_for_group_poll(mut memory)!
	wait_for_group_poll(mut cpu)!
	wait_for_group_poll(mut counts)!
	group_control(report_batch + '/pids.max', '29')!
	C.usleep(1_400_000)
	if !memory.is_alive() || !cpu.is_alive() {
		return error('group pressure filter stopped after a task limit notification')
	}
	group_control(report_batch + '/memory.high', '1048576')!
	memory.wait()
	changed := require_pressure_observation(os.Result{exit_code: memory.code,
		output: memory.stdout_slurp() + memory.stderr_slurp()}, target, 30)!
	if changed.resource != ?string('memory') || changed.status != 'limit' || changed.updates.len != 1
		|| changed.updates[0].snapshot.pressure.memory.high_bytes != ?u64(1048576)
		|| changed.initial.pressure.memory.high_bytes == ?u64(1048576) {
		return error('memory filter did not return the changed memory control after the ignored task limit')
	}
	counts.wait()
	require_pressure_counts(os.Result{exit_code: counts.code,
		output: counts.stdout_slurp() + counts.stderr_slurp()}, 'limit', 2, 1, 1)!
	cpu.wait()
	timed := require_pressure_observation(os.Result{exit_code: cpu.code,
		output: cpu.stdout_slurp() + cpu.stderr_slurp()}, target, 30)!
	if timed.resource != ?string('cpu') || timed.status != 'timeout' || timed.updates.len != 0 || timed.elapsed_ms < 4800 {
		return error('CPU filter counted an unrelated notification or ended before its deadline')
	}
	group_control(report_batch + '/pids.max', '30')!
}

fn check_group_pressure_ordinary(target int) ! {
	if !ordinary_group_credentials() { return error('cannot switch to the ordinary pressure observer') }
	view := require_group_pressure(run(program, ['wait-process-group-pressure', target.str(), '1']), target, 30)!
	if view.status != 'timeout' || view.update != none || view.waited_ms < 900 {
		return error('idle pressure wait did not acknowledge the initial generation before polling')
	}
	foreign := run(program, ['wait-process-group-pressure', '1', '1'])
	if foreign.exit_code == 0 || foreign.output.contains('"initial"') {
		return error('group pressure wait exposed an uninspectable process')
	}
	admin := require_pressure_observation(run(admin_program, ['diagnostics', 'observe-process-group-pressure',
		target.str(), '1', '2']), target, 30)!
	if admin.status != 'timeout' || admin.updates.len != 0 || admin.elapsed_ms < 900 {
		return error('idle administrator observation did not keep the caller\'s verified group')
	}
	blocked := run(admin_program, ['diagnostics', 'observe-process-group-pressure', '1', '1', '2'])
	if blocked.exit_code == 0 || blocked.output.contains('"initial"') {
		return error('administrator pressure observation exposed an uninspectable process')
	}
	filtered := require_pressure_observation(run(admin_program, ['diagnostics', 'observe-process-group-pressure-for',
		target.str(), '1', '1', 'tasks']), target, 30)!
	if filtered.resource != ?string('tasks') || filtered.status != 'timeout' || filtered.updates.len != 0 {
		return error('ordinary resource filter did not report an idle task quota')
	}
	denied := run(admin_program, ['diagnostics', 'observe-process-group-pressure-for', '1', '1', '1', 'tasks'])
	if denied.exit_code == 0 || denied.output.contains('"initial"') {
		return error('resource filter exposed an uninspectable process through the administrative command')
	}
	require_pressure_counts(run(admin_program, ['diagnostics', 'export-process-group-pressure', target.str(),
		'1', '2']), 'timeout', 0, 0, 0)!
	for result in [run(program, ['export-process-group-pressure', '1', '1', '2']),
		run(admin_program, ['diagnostics', 'export-process-group-pressure', '1', '1', '2'])] {
		if result.exit_code == 0 || result.output.contains('"update_count"') {
			return error('group pressure export exposed an uninspectable process')
		}
	}
}

fn check_group_pressure_bind(target int) ! {
	source := report_batch + '/nested/resource.pressure'
	destination := report_batch + '/resource.pressure'
	if C.mount(source.str, destination.str, unsafe { nil }, u64(C.MS_BIND), unsafe { nil }) != 0 {
		return error('cannot set up the same-device pressure control substitution: errno ${C.errno}')
	}
	defer { C.umount2(destination.str, 0) }
	result := run(program, ['wait-process-group-pressure', target.str(), '1'])
	if result.exit_code == 0 || result.output.contains('"initial"')
		|| !result.output.contains('pressure control is unavailable') {
		return error('group pressure wait accepted a substituted control')
	}
	observed := run(program, ['observe-process-group-pressure', target.str(), '1', '2'])
	if observed.exit_code == 0 || observed.output.contains('"initial"')
		|| !observed.output.contains('pressure control is unavailable') {
		return error('group pressure observation accepted a substituted control')
	}
	counts := run(program, ['export-process-group-pressure', target.str(), '1', '2'])
	if counts.exit_code == 0 || counts.output.contains('"update_count"')
		|| !counts.output.contains('pressure control is unavailable') {
		return error('group pressure export accepted a substituted control')
	}
}

fn test_process_group_pressure_guest() ! {
	prepare_process_group_fixture()!
	defer { C.umount2(group_mount_path.str, 0) }
	target := start_group_worker(report_batch)!
	defer { stop_group_worker(target) }
	check_group_pressure_notification(target)!
	check_group_pressure_move(target)!
	check_group_pressure_observation(target)!
	check_group_pressure_observation_move(target)!
	check_group_pressure_resource_filter(target)!
	check_group_pressure_bind(target)!
	observer := C.fork()
	if observer == 0 {
		check_group_pressure_ordinary(target) or {
			report(err.msg())
			C._exit(1)
			return
		}
		C._exit(0)
		return
	}
	mut status := 0
	if observer < 0 || C.waitpid(observer, &status, 0) != observer || status != 0 {
		return error('ordinary group pressure checks failed')
	}
	for invalid in [run(program, ['wait-process-group-pressure', target.str(), '31']),
		run(program, ['wait-process-group-pressure', target.str(), '1', '/tmp'])] {
		if invalid.exit_code == 0 || invalid.output.contains('"initial"') {
			return error('group pressure wait accepted invalid arguments')
		}
	}
	for args in [[target.str(), '31', '1'], [target.str(), '1', '33'],
		[target.str(), '1', '1', '--system']] {
		invalid := run(program, ['export-process-group-pressure', ...args])
		if invalid.exit_code == 0 || invalid.output.contains('"update_count"') {
			return error('group pressure export accepted invalid arguments')
		}
	}
	report('HWTEST PROCESS GROUP PRESSURE PASS notification, timeout, move, and same-device bind refusal')
	report('HWTEST PROCESS GROUP PRESSURE OBSERVATION PASS ordered updates, limit, deadline and caller scope')
	report('HWTEST PROCESS GROUP PRESSURE FILTER PASS ignores unrelated notifications and preserves caller scope')
	report('HWTEST PROCESS GROUP PRESSURE EXPORT PASS counts only, deadline, limit, caller scope and refusal')
}
