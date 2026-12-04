// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.activitygroupio
import time

const process_group_delta_syntax = 'process-group-delta-json PID SECONDS'

struct ProcessGroupDelta {
	version         int = 1
	pid             int
	cgroup          string
	elapsed_ms      u64
	cpu             activitygroupio.CpuTimes
	task_denials    ?u64
	disk            ?activitygroupio.DiskIo
	pressure_events ?GroupPressureEvents
}

fn (report ProcessGroupReport) interval_counters() [11]?u64 {
	pressure := report.pressure_events or { GroupPressureEvents{} }
	return [report.cpu.usage_ns, report.cpu.user_ns, report.cpu.system_ns, report.cpu.throttled_ns,
		report.cpu.periods_elapsed, report.tasks.denials, pressure.memory_high, pressure.memory_max,
		pressure.swap_max, pressure.cpu_throttles, pressure.io_throttles]!
}

fn group_disk_delta(before activitygroupio.DiskIo, after activitygroupio.DiskIo) !activitygroupio.DiskIo {
	if after.read_bytes < before.read_bytes || after.write_bytes < before.write_bytes
		|| after.read_ops < before.read_ops || after.write_ops < before.write_ops {
		return error('process group disk counters went backwards')
	}
	return activitygroupio.DiskIo{
		read_bytes:  after.read_bytes - before.read_bytes
		write_bytes: after.write_bytes - before.write_bytes
		read_ops:    after.read_ops - before.read_ops
		write_ops:   after.write_ops - before.write_ops
	}
}

fn process_group_delta(before ProcessGroupSample, after ProcessGroupSample) !ProcessGroupDelta {
	if before.process_identity == 0 || before.process_identity != after.process_identity
		|| before.report.pid != after.report.pid {
		return error('process changed between group samples')
	}
	if before.device != after.device || before.inode != after.inode || before.report.cgroup != after.report.cgroup {
		return error('process group changed between samples')
	}
	if after.at_ns <= before.at_ns || after.at_ns - before.at_ns < u64(time.millisecond) {
		return error('process group sampling clock did not advance')
	}
	previous := before.report.interval_counters()
	current := after.report.interval_counters()
	mut changes := [11]?u64{}
	for index in 0 .. changes.len {
		old := previous[index] or { continue }
		new := current[index] or { continue }
		if new < old { return error('process group counters went backwards') }
		changes[index] = new - old
	}
	disk := if old := before.report.disk {
		if new := after.report.disk {
			?activitygroupio.DiskIo(group_disk_delta(old, new)!)
		} else {
			none
		}
	} else {
		none
	}
	return ProcessGroupDelta{
		pid:             after.report.pid
		cgroup:          after.report.cgroup
		elapsed_ms:      (after.at_ns - before.at_ns) / u64(time.millisecond)
		cpu:             activitygroupio.CpuTimes{
			usage_ns:        changes[0]
			user_ns:         changes[1]
			system_ns:       changes[2]
			throttled_ns:    changes[3]
			periods_elapsed: changes[4]
		}
		task_denials:    changes[5]
		disk:            disk
		pressure_events: GroupPressureEvents{
			memory_high:   changes[6]
			memory_max:    changes[7]
			swap_max:      changes[8]
			cpu_throttles: changes[9]
			io_throttles:  changes[10]
		}.when_available()
	}
}

fn parse_process_group_interval(args []string) !(int, int) {
	if args.len != 2 { return error('usage: vinix-diagnostics ${process_group_delta_syntax}') }
	pid := positive_id(args[0])!
	seconds := decimal(args[1]) or { return error('process group sampling duration must be 1 to 10 seconds') }
	if seconds < 1 || seconds > 10 {
		return error('process group sampling duration must be 1 to 10 seconds')
	}
	return pid, seconds
}

fn sample_process_group_interval(args []string) !ProcessGroupDelta {
	pid, seconds := parse_process_group_interval(args)!
	before := capture_process_group(pid)!
	defer { release_task_bytes(before.report.cgroup.str, u32(before.report.cgroup.len)) }
	time.sleep(seconds * time.second)
	after := capture_process_group(pid)!
	defer { release_task_bytes(after.report.cgroup.str, u32(after.report.cgroup.len)) }
	report := process_group_delta(before, after)!
	return ProcessGroupDelta{ ...report, cgroup: after.report.cgroup.clone() }
}
