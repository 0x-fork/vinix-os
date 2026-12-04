// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.activitygroupio

const process_group_io_limits_syntax = 'process-group-io-limits-json PID'

struct ProcessGroupIoLimits {
	version int = 1
	pid     int
	cgroup  string
	devices ?[]GroupIoDeviceLimit
}

struct GroupIoDeviceLimit {
	major                  u64
	minor                  u64
	read_bytes_per_second  ?u64
	write_bytes_per_second ?u64
	read_ops_per_second    ?u64
	write_ops_per_second   ?u64
}

fn group_io_rate(rate u64) ?u64 {
	return if rate == 0 { none } else { rate }
}

fn group_io_device_compare(a &GroupIoDeviceLimit, b &GroupIoDeviceLimit) int {
	if a.major != b.major { return int(a.major) - int(b.major) }
	return int(a.minor) - int(b.minor)
}

fn read_group_io_devices(directory int, device u64) ?[]GroupIoDeviceLimit {
	mut buffer := [activitygroupio.disk_stat_read_limit]u8{}
	table := activitygroupio.disk_limit_table(directory, device, &buffer[0], buffer.len)?
	mut devices := []GroupIoDeviceLimit{cap: table.count}
	for index in 0 .. table.count {
		row := table.rows[index]
		if !row.limited() { continue }
		devices << GroupIoDeviceLimit{
			major:                  row.major()
			minor:                  row.minor()
			read_bytes_per_second:  group_io_rate(row.read_bytes_per_second)
			write_bytes_per_second: group_io_rate(row.write_bytes_per_second)
			read_ops_per_second:    group_io_rate(row.read_ops_per_second)
			write_ops_per_second:   group_io_rate(row.write_ops_per_second)
		}
	}
	devices.sort_with_compare(group_io_device_compare)
	return devices
}

fn (report &ProcessGroupIoLimits) release() {
	if devices := report.devices { unsafe { devices.free() } }
	release_task_bytes(report.cgroup.str, u32(report.cgroup.len))
}

fn read_process_group_io_limits(args []string) !ProcessGroupIoLimits {
	if args.len != 1 { return error('usage: vinix-diagnostics ${process_group_io_limits_syntax}') }
	pid := positive_id(args[0])!
	process := capture_process_io(pid)!
	binding := read_group_binding(pid, process.identity)!
	defer { release_task_bytes(binding.path.str, u32(binding.path.len)) }
	bound := find_bound_group_directory(binding)!
	defer { C.close(bound.fd) }
	report := ProcessGroupIoLimits{
		pid:     pid
		cgroup:  binding.path.clone()
		devices: read_group_io_devices(bound.fd, binding.device)
	}
	verify_group_target(pid, process.identity, binding, 'during group I/O limit inspection') or {
		report.release()
		return err
	}
	return report
}
