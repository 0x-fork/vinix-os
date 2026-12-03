// SPDX-License-Identifier: GPL-2.0-or-later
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
}

fn test_process_group_pressure_guest() ! {
	prepare_process_group_fixture()!
	defer { C.umount2(group_mount_path.str, 0) }
	target := start_group_worker(report_batch)!
	defer { stop_group_worker(target) }
	check_group_pressure_notification(target)!
	check_group_pressure_move(target)!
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
	report('HWTEST PROCESS GROUP PRESSURE PASS notification, timeout, move, and same-device bind refusal')
}
