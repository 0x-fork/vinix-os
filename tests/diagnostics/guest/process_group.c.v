// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.activitygroupio
import json2
import os

#include <sys/mount.h>

fn C.mount(&char, &char, &char, u64, voidptr) i32
fn C.umount2(&char, i32) i32
fn C.execl(&char, &char, ...&char) i32

const group_mount_path = '/tmp/group watch'
const report_batch = group_mount_path + '/batch'

struct ObservedGroupProcesses {
	direct  u64 @[required]
	subtree u64 @[required]
}

struct ObservedGroupPressureEvents {
	memory_high   ?u64
	memory_max    ?u64
	swap_max      ?u64
	cpu_throttles ?u64
	io_throttles  ?u64
}

struct ObservedProcessGroup {
	version           int @[required]
	pid               int @[required]
	cgroup            string @[required]
	processes         ObservedGroupProcesses @[required]
	cpu               activitygroupio.CpuTimes @[required]
	cpu_limit         ?activitygroupio.CpuLimit
	tasks             activitygroupio.TaskSnapshot @[required]
	memory_bytes      ?u64
	memory_peak_bytes ?u64
	disk              ?activitygroupio.DiskIo
	pressure_events   ?ObservedGroupPressureEvents
}

fn group_control(path string, value string) ! {
	fd := C.open(path.str, C.O_WRONLY | C.O_CLOEXEC, 0)
	if fd < 0 { return error('cannot open ${path}: errno ${C.errno}') }
	defer { C.close(fd) }
	if C.write(fd, value.str, value.len) != value.len {
		return error('cannot write ${path}: errno ${C.errno}')
	}
}

fn ordinary_group_credentials() bool {
	return C.setgid(1000) == 0 && C.setuid(1000) == 0 && C.geteuid() == 1000
		&& C.prctl(C.PR_SET_DUMPABLE, 1, 0, 0, 0) == 0
}

fn stop_group_worker(pid int) {
	C.kill(pid, C.SIGKILL)
	mut status := 0
	C.waitpid(pid, &status, 0)
}

fn start_group_worker(path string) !int {
	return spawn_group_worker(path, false)
}

fn run_group_worker(ready int) {
	if !ordinary_group_credentials() || C.write(ready, c'R', 1) != 1 {
		C._exit(1)
		return
	}
	C.close(ready)
	for { C.pause() }
}

fn spawn_group_worker(path string, independent_memory bool) !int {
	mut pipe := [2]i32{}
	if C.pipe(&pipe[0]) != 0 { return error('cannot open resource group worker synchronization') }
	ready := pipe[1].str()
	pid := C.fork()
	if pid == 0 {
		C.close(pipe[0])
		if independent_memory {
			C.execl(c'/sbin/init', c'init', c'--group-worker', ready.str, unsafe { nil })
			C._exit(127)
			return 0
		}
		run_group_worker(pipe[1])
		return 0
	}
	C.close(pipe[1])
	defer { C.close(pipe[0]) }
	if pid < 0 { return error('cannot start resource group worker') }
	mut response := u8(0)
	if C.read(pipe[0], &response, 1) != 1 || response != `R` {
		stop_group_worker(pid)
		return error('resource group worker failed to start')
	}
	group_control(path + '/cgroup.procs', pid.str()) or {
		stop_group_worker(pid)
		return err
	}
	return pid
}

fn verify_group_report(result os.Result, pid int, substituted_control string) ! {
	if result.exit_code != 0 { return error('resource group report failed: ${result.output}') }
	raw := json2.decode[ObservedProcessGroup](result.output, strict: true)!
	if raw.version != 1 || raw.pid != pid || raw.cgroup != '/batch'
		|| raw.processes != ObservedGroupProcesses{direct: 1, subtree: 2}
		|| raw.tasks.current != ?u64(2) || raw.tasks.limit != ?i64(32)
		|| raw.cpu.usage_ns == none || raw.disk == none {
		return error('resource group report did not match the staged hierarchy: ${result.output}')
	}
	if substituted_control != 'cpu.max' {
		if raw.cpu_limit != ?activitygroupio.CpuLimit(activitygroupio.CpuLimit{quota_us: 50000, period_us: 100000}) {
			return error('unexpected resource group quota: ${result.output}')
		}
	} else if raw.cpu_limit != none {
		return error('report trusted a bind mount over the CPU quota')
	}
	if substituted_control == 'resource.pressure' {
		if raw.pressure_events != none || raw.memory_bytes != none || raw.memory_peak_bytes != none {
			return error('report trusted a bind mount over the pressure control')
		}
	} else if raw.pressure_events != ?ObservedGroupPressureEvents(ObservedGroupPressureEvents{
		memory_high: 0, memory_max: 0, swap_max: 0, cpu_throttles: 0, io_throttles: 0
	}) || raw.memory_bytes == none {
		return error('idle group did not return verified zero pressure event counts: ${result.output}')
	}
}

fn check_group_ordinary(target int, nested int) ! {
	if !ordinary_group_credentials() { return error('cannot switch to ordinary group observer') }
	verify_group_report(run('/usr/bin/vinix-admin', ['diagnostics', 'process-group-json', target.str()]), target, '')!
	foreign := run(program, ['process-group-json', '1'])
	if foreign.exit_code == 0 || foreign.output.contains('"cgroup"') {
		return error('ordinary group report exposed an uninspectable process')
	}
	verify_group_placement(admin_program, ['diagnostics', 'process-group-placement-json', nested.str()],
		expected_nested_placement(nested))!
	check_denied(admin_program, ['diagnostics', 'process-group-placement-json', '1'])!
	verify_group_memory(run(admin_program, ['diagnostics', 'process-group-memory-json', target.str()]), target, '')!
	check_denied(admin_program, ['diagnostics', 'process-group-memory-json', '1'])!
	verify_group_topology(run(admin_program, ['diagnostics', 'process-group-topology-json', nested.str()]), expected_nested_topology(nested))!
	check_denied(program, ['process-group-topology-json', '1'])!
	check_denied(admin_program, ['diagnostics', 'process-group-topology-json', '1'])!
}

fn check_group_control_substitution(target int, control string, content string, counts bool) ! {
	source := '/tmp/impostor-${control}'
	destination := report_batch + '/' + control
	os.write_file(source, content)!
	if C.mount(source.str, destination.str, unsafe { nil }, u64(C.MS_BIND), unsafe { nil }) != 0 {
		return error('cannot bind the group fixture substitution: errno ${C.errno}')
	}
	defer { C.umount2(destination.str, 0) }
	result := run(program, ['process-group-json', target.str()])
	if counts {
		if result.exit_code == 0 || result.output.contains('"cgroup"') {
			return error('resource group report accepted a substitute count file')
		}
		check_no_process_counter_report(['process-group-placement-json', target.str()])!
		check_no_process_counter_report(['process-group-memory-json', target.str()])!
		check_no_process_counter_report(['process-group-topology-json', target.str()])!
	} else {
		verify_group_report(result, target, control)!
	}
}

fn prepare_process_group_fixture() ! {
	os.mkdir(group_mount_path)!
	if C.mount(c'none', group_mount_path.str, c'cgroup2', 0, unsafe { nil }) != 0 {
		return error('cannot mount resource group report hierarchy: errno ${C.errno}')
	}
	os.mkdir(report_batch)!
	os.mkdir(report_batch + '/nested')!
	group_control(report_batch + '/cpu.max', '50000 100000')!
	group_control(report_batch + '/pids.max', '32')!
}

fn test_process_group_guest() ! {
	prepare_process_group_fixture()!
	defer { C.umount2(group_mount_path.str, 0) }
	// The kernel apportions fork-shared pages. Exec gives these workers their
	// own mappings before the memory checks compare separately acquired samples.
	target := spawn_group_worker(report_batch, true)!
	defer { stop_group_worker(target) }
	nested := spawn_group_worker(report_batch + '/nested', true)!
	defer { stop_group_worker(nested) }
	verify_group_report(run(program, ['process-group-json', target.str()]), target, '')!
	check_group_placement(target, nested)!
	check_group_memory(target)!
	check_group_topology(target, nested)!
	help := run(admin_program, ['help', 'diagnostics'])
	if !help.output.contains('diagnostics process-group-json PID')
		|| !help.output.contains('diagnostics process-group-placement-json PID')
		|| !help.output.contains('diagnostics process-group-memory-json PID')
		|| !help.output.contains('diagnostics process-group-topology-json PID') {
		return error('resource group report missing from help')
	}
	if !run(program, ['help']).output.contains('vinix-diagnostics process-group-topology-json PID') {
		return error('group topology command missing from direct diagnostics help')
	}
	for invalid in [run(program, ['process-group-json', '0']),
		run('/usr/bin/vinix-admin', ['diagnostics', 'process-group-json', target.str(), '/tmp'])] {
		if invalid.exit_code == 0 || invalid.output.contains('"cgroup"') {
			return error('resource group report accepted invalid arguments')
		}
	}
	for args in [['process-group-placement-json', '0'], ['process-group-placement-json', target.str(), '/tmp']] {
		check_no_process_counter_report(args)!
	}
	check_no_process_counter_report(['process-group-memory-json', '1/../2'])!
	check_no_process_counter_report(['process-group-memory-json', target.str(), '/tmp'])!
	check_no_process_counter_report(['process-group-topology-json', '1/../2'])!
	check_no_process_counter_report(['process-group-topology-json', target.str(), '/tmp'])!
	observer := C.fork()
	if observer == 0 {
		check_group_ordinary(target, nested) or {
			report(err.msg())
			C._exit(1)
			return
		}
		C._exit(0)
		return
	}
	mut status := 0
	if observer < 0 || C.waitpid(observer, &status, 0) != observer || status != 0 {
		return error('ordinary resource group checks failed')
	}
	check_group_control_substitution(target, 'cpu.max', '51000 100000\n', false)!
	check_group_control_substitution(target, 'resource.pressure',
		'level normal\nmemory_high_events 99\ncpu_throttled_events 98\nio_throttled_events 97\n', false)!
	check_group_control_substitution(target, 'cgroup.vinix.processes', 'direct 1\nsubtree 2\n', true)!
	verify_group_report(run(program, ['process-group-json', target.str()]), target, '')!
	report('HWTEST PROCESS GROUP PASS verified subtree counters, zero pressure events, caller credentials and mount substitution')
	report('HWTEST PROCESS GROUP PLACEMENT PASS configured and inherited placement, controller lists and access checks')
	report('HWTEST PROCESS GROUP MEMORY PASS verified usage, limits, OOM policy and caller scope')
	report('HWTEST PROCESS GROUP TOPOLOGY PASS verified counts, topology limits, local and inherited freeze, caller scope and control substitution')
}
