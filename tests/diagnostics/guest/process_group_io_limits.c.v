// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import json2
import os

#include <sys/mount.h>

struct ObservedGroupIoDeviceLimit {
	major                  u64 @[required]
	minor                  u64 @[required]
	read_bytes_per_second  ?u64
	write_bytes_per_second ?u64
	read_ops_per_second    ?u64
	write_ops_per_second   ?u64
}

struct ObservedGroupIoLimits {
	version int    @[required]
	pid     int    @[required]
	cgroup  string @[required]
	devices ?[]ObservedGroupIoDeviceLimit
}

fn expected_batch_io_limits(pid int) ObservedGroupIoLimits {
	return ObservedGroupIoLimits{
		version: 1
		pid:     pid
		cgroup:  '/batch'
		devices: [ObservedGroupIoDeviceLimit{
			major:                 8
			minor:                 2
			read_bytes_per_second: 262144
			read_ops_per_second:   1024
		}, ObservedGroupIoDeviceLimit{
			major:                  8
			minor:                  17
			write_bytes_per_second: max_u64
			write_ops_per_second:   2048
		}]
	}
}

fn verify_group_io_limits(result os.Result, expected ObservedGroupIoLimits) ! {
	if result.exit_code != 0 { return error('group I/O limit command failed: ${result.output}') }
	observed := json2.decode[ObservedGroupIoLimits](result.output, strict: true)!
	if observed.version != expected.version || observed.pid != expected.pid
		|| observed.cgroup != expected.cgroup || observed.devices != expected.devices {
		return error('group I/O limits did not match the fixture: ${result.output}')
	}
}

fn check_group_io_limits(target int, nested int) ! {
	parent_args := ['process-group-io-limits-json', target.str()]
	child_args := ['process-group-io-limits-json', nested.str()]
	parent_control := report_batch + '/io.max'
	child_control := report_batch + '/nested/io.max'
	parent := expected_batch_io_limits(target)
	no_devices := []ObservedGroupIoDeviceLimit{}
	verify_group_io_limits(run(program, parent_args), ObservedGroupIoLimits{ ...parent, devices: no_devices })!
	group_control(parent_control, '8:17 wbps=18446744073709551615 wiops=2048')!
	group_control(parent_control, '8:2 rbps=262144 riops=1024')!
	verify_group_io_limits(run(program, parent_args), parent)!
	child := ObservedGroupIoLimits{ version: 1, pid: nested, cgroup: '/batch/nested', devices: no_devices }
	verify_group_io_limits(run(program, child_args), child)!
	if C.mount(parent_control.str, child_control.str, unsafe { nil }, u64(C.MS_BIND), unsafe { nil }) != 0 {
		return error('could not bind the same-device io.max substitute: errno ${C.errno}')
	}
	result := run(program, child_args)
	if C.umount2(child_control.str, 0) != 0 { return error('could not unmount io.max substitute') }
	verify_group_io_limits(result, ObservedGroupIoLimits{ ...child, devices: none })!
	verify_group_io_limits(run(program, child_args), child)!
	group_control(parent_control, '8:17 wbps=max wiops=max')!
	devices := parent.devices or { return error('fixture has no limits') }
	verify_group_io_limits(run(program, parent_args), ObservedGroupIoLimits{ ...parent, devices: [devices[0]] })!
	group_control(parent_control, '8:17 wbps=18446744073709551615 wiops=2048')!
}

fn check_group_io_limits_ordinary(target int) ! {
	if !ordinary_group_credentials() { return error('cannot switch to ordinary group observer') }
	verify_group_io_limits(run(admin_program, ['diagnostics', 'process-group-io-limits-json',
		target.str()]),
		expected_batch_io_limits(target))!
	check_denied(program, ['process-group-io-limits-json', '1'])!
	check_denied(admin_program, ['diagnostics', 'process-group-io-limits-json', '1'])!
}

fn check_group_io_limits_binding(target int) ! {
	control := report_batch + '/cgroup.vinix.processes'
	substitute := report_batch + '/nested/cgroup.vinix.processes'
	if C.mount(substitute.str, control.str, unsafe { nil }, u64(C.MS_BIND), unsafe { nil }) != 0 {
		return error('could not bind the group identity substitute: errno ${C.errno}')
	}
	defer { C.umount2(control.str, 0) }
	check_no_process_counter_report(['process-group-io-limits-json', target.str()])!
}

fn test_process_group_io_limits_guest() ! {
	prepare_process_group_fixture()!
	defer { C.umount2(group_mount_path.str, 0) }
	target := start_group_worker(report_batch)!
	defer { stop_group_worker(target) }
	nested := start_group_worker(report_batch + '/nested')!
	defer { stop_group_worker(nested) }
	check_group_io_limits(target, nested)!
	if !run(program, ['help']).output.contains('vinix-diagnostics process-group-io-limits-json PID')
		|| !run(admin_program, ['help', 'diagnostics']).output.contains('diagnostics process-group-io-limits-json PID') {
		return error('group I/O limits missing from help')
	}
	check_no_process_counter_report(['process-group-io-limits-json', '0'])!
	check_no_process_counter_report(['process-group-io-limits-json', target.str(), '/tmp'])!
	observer := C.fork()
	if observer == 0 {
		check_group_io_limits_ordinary(target) or {
			report(err.msg())
			C._exit(1)
			return
		}
		C._exit(0)
		return
	}
	mut status := 0
	if observer < 0 || C.waitpid(observer, &status, 0) != observer || status != 0 {
		return error('ordinary group I/O limits checks failed')
	}
	check_group_io_limits_binding(target)!
	report('HWTEST PROCESS GROUP IO LIMITS PASS verified local device rates, empty and unavailable controls, and caller scope')
}
