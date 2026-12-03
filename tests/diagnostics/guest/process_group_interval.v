// SPDX-License-Identifier: GPL-2.0-or-later
module main

import desktop.activitygroupio
import json2
import os
import time

struct ObservedProcessGroupDelta {
	version      int @[required]
	pid          int @[required]
	cgroup       string @[required]
	elapsed_ms   u64 @[required]
	cpu          activitygroupio.CpuTimes @[required]
	task_denials ?u64
	disk         ?activitygroupio.DiskIo
}

fn run_group_interval_workload(disk int) ! {
	mut gate := [2]i32{}
	if C.pipe(&gate[0]) != 0 { return error('cannot synchronize the group interval workload') }
	worker := C.fork()
	if worker == 0 {
		C.close(gate[1])
		mut start := u8(0)
		if C.read(gate[0], &start, 1) != 1 || start != `x` {
			C._exit(1)
			return
		}
		C.close(gate[0])
		system_io_disk_transfer(disk) or {
			report(err.msg())
			C._exit(2)
			return
		}
		deadline := time.sys_mono_now() + 160_000_000
		for time.sys_mono_now() < deadline {}
		C._exit(0)
		return
	}
	C.close(gate[0])
	defer { C.close(gate[1]) }
	if worker < 0 { return error('cannot fork the group interval workload') }
	group_control(report_batch + '/nested/cgroup.procs', worker.str()) or {
		stop_group_worker(worker)
		return err
	}
	release_wait(gate[1], `x`) or {
		stop_group_worker(worker)
		return err
	}
	mut status := 0
	if C.waitpid(worker, &status, 0) != worker || status != 0 {
		return error('group interval workload failed')
	}
}

fn require_group_interval(result os.Result, pid int, minimum_ms u64) !ObservedProcessGroupDelta {
	if result.exit_code != 0 { return error('group interval failed: ${result.output}') }
	view := json2.decode[ObservedProcessGroupDelta](result.output, strict: true)!
	if view.version != 1 || view.pid != pid || view.cgroup != '/batch' || view.elapsed_ms < minimum_ms
		|| view.cpu.usage_ns == none || view.task_denials != ?u64(0) || view.disk == none {
		return error('incomplete group interval: ${result.output}')
	}
	return view
}

fn group_interval_ordinary(target int) ! {
	if !ordinary_group_credentials() { return error('cannot switch to ordinary group interval observer') }
	view := require_group_interval(run('/usr/bin/vinix-admin', ['diagnostics', 'process-group-delta-json',
		target.str(), '1']), target, 900)!
	if view.disk != ?activitygroupio.DiskIo(activitygroupio.DiskIo{}) {
		return error('idle group interval reported disk traffic')
	}
	foreign := run(program, ['process-group-delta-json', '1', '1'])
	if foreign.exit_code == 0 || foreign.output.contains('"elapsed_ms"') {
		return error('ordinary group interval exposed an uninspectable process')
	}
}

fn check_group_interval_move(target int) ! {
	mut sampler := start_observer(['process-group-delta-json', target.str(), '2'])
	defer { close_observer(mut sampler) }
	wait_for_diagnostics_sleep(mut sampler)!
	group_control(report_batch + '/nested/cgroup.procs', target.str())!
	sampler.wait()
	if sampler.code == 0 || sampler.stdout_slurp() != '' || !sampler.stderr_slurp().contains('group changed') {
		return error('group interval accepted a process that moved during the sample')
	}
	group_control(report_batch + '/cgroup.procs', target.str())!
}

fn test_process_group_interval_guest() ! {
	prepare_process_group_fixture()!
	defer { C.umount2(group_mount_path.str, 0) }
	target := start_group_worker(report_batch)!
	defer { stop_group_worker(target) }
	disk := system_io_fixture_disk()!
	defer { C.close(disk) }
	mut sampler := start_observer(['process-group-delta-json', target.str(), '3'])
	defer { close_observer(mut sampler) }
	wait_for_diagnostics_sleep(mut sampler)!
	run_group_interval_workload(disk)!
	sampler.wait()
	view := require_group_interval(os.Result{exit_code: sampler.code,
		output: sampler.stdout_slurp() + sampler.stderr_slurp()}, target, 2900)!
	disk_delta := view.disk or { return error('group interval has no verified disk counters') }
	if disk_delta.read_bytes != system_io_disk_bytes || disk_delta.write_bytes != system_io_disk_bytes
		|| disk_delta.read_ops == 0 || disk_delta.write_ops == 0 || (view.cpu.usage_ns or { u64(0) }) == 0 {
		return error('group interval missed the nested CPU or disk workload: ${view}')
	}
	check_group_interval_move(target)!
	observer := C.fork()
	if observer == 0 {
		group_interval_ordinary(target) or {
			report(err.msg())
			C._exit(1)
			return
		}
		C._exit(0)
		return
	}
	mut status := 0
	if observer < 0 || C.waitpid(observer, &status, 0) != observer || status != 0 {
		return error('ordinary group interval checks failed')
	}
	for invalid in [run(program, ['process-group-delta-json', target.str(), '0']),
		run('/usr/bin/vinix-admin', ['diagnostics', 'process-group-delta-json', target.str(), '1', '/tmp'])] {
		if invalid.exit_code == 0 || invalid.output.contains('"elapsed_ms"') {
			return error('group interval accepted invalid arguments')
		}
	}
	report('HWTEST PROCESS GROUP INTERVAL PASS nested CPU and block I/O, move refusal, and caller scope')
}
