// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.activitygroupio
import json2

fn test_group_interval_preserves_exact_changes_and_missing_counters() ! {
	previous := ProcessGroupReport{
		pid:    14
		cgroup: '/batch'
		cpu:    activitygroupio.CpuTimes{ usage_ns: max_u64 - 100, user_ns: 10, system_ns: 52, periods_elapsed: 8 }
		tasks:  activitygroupio.TaskSnapshot{ denials: 14 }
		disk:   activitygroupio.DiskIo{ read_bytes: 90, write_bytes: 200, read_ops: 13, write_ops: 27 }
	}
	current := ProcessGroupReport{
		...previous
		cpu:   activitygroupio.CpuTimes{ usage_ns: max_u64 - 1, user_ns: 10, throttled_ns: 344, periods_elapsed: 11 }
		tasks: activitygroupio.TaskSnapshot{ denials: 19 }
		disk:  activitygroupio.DiskIo{ read_bytes: 100, write_bytes: 221, read_ops: 13, write_ops: 30 }
	}
	before := ProcessGroupSample{14, 27, 39, 7_000_000, previous}
	after := ProcessGroupSample{ ...before, report: current, at_ns: 1_008_123_000 }
	assert json2.encode(process_group_delta(before, after)!) == '{"version":1,"pid":14,"cgroup":"/batch","elapsed_ms":1001,"cpu":{"usage_ns":99,"user_ns":0,"periods_elapsed":3},"task_denials":5,"disk":{"read_bytes":10,"write_bytes":21,"read_ops":0,"write_ops":3}}'
	unavailable := ProcessGroupSample{ ...after, report: ProcessGroupReport{ ...current, disk: none } }
	assert process_group_delta(before, unavailable)!.disk == none
}

fn test_group_interval_refuses_changed_identity_backwards_counters_and_invalid_clock() ! {
	before_report := ProcessGroupReport{
		pid:    19
		cgroup: '/batch'
		cpu:    activitygroupio.CpuTimes{ usage_ns: 5000 }
		disk:   activitygroupio.DiskIo{ read_bytes: 30, read_ops: 11 }
	}
	before := ProcessGroupSample{31, 8, 22, 10_000_000, before_report}
	after := ProcessGroupSample{ ...before, at_ns: 1_010_000_000 }
	for invalid in [ProcessGroupSample{ ...after, process_identity: 32 },
		ProcessGroupSample{ ...after, device: 9 }, ProcessGroupSample{ ...after, inode: 23 },
		ProcessGroupSample{ ...after, at_ns: before.at_ns + 1 },
		ProcessGroupSample{ ...after, report: ProcessGroupReport{ ...before_report, cgroup: '/other' } },
		ProcessGroupSample{ ...after, report: ProcessGroupReport{ ...before_report, cpu: activitygroupio.CpuTimes{ usage_ns: 4999 } } },
		ProcessGroupSample{ ...after, report: ProcessGroupReport{ ...before_report, disk: activitygroupio.DiskIo{ read_bytes: 40, read_ops: 10 } } }] {
		if _ := process_group_delta(before, invalid) {
			assert false, 'accepted a changed group sample'
		}
	}
}

fn test_group_pressure_counters_use_verified_fields_at_both_endpoints() ! {
	assert group_pressure_events(activitygroupio.PressureSnapshot{}) == none
	start := group_pressure_events(activitygroupio.PressureSnapshot{
		memory: activitygroupio.MemoryControls{high_events: 4, max_events: 0}
		swap_limit_events: 2
		summary: activitygroupio.PressureSummary{cpu_throttles: 10, io_throttles: 0}
	})?
	finish := group_pressure_events(activitygroupio.PressureSnapshot{
		memory: activitygroupio.MemoryControls{high_events: 9, max_events: 0}
		swap_limit_events: 3
	})?
	initial := ProcessGroupReport{pid: 14, cgroup: '/batch', pressure_events: start}
	before := ProcessGroupSample{14, 27, 39, 7_000_000, initial}
	after := ProcessGroupSample{
		...before
		at_ns: 1_007_000_000
		report: ProcessGroupReport{...initial, pressure_events: finish}
	}
	changes := process_group_delta(before, after)!.pressure_events
	assert changes == ?GroupPressureEvents(GroupPressureEvents{memory_high: 5, memory_max: 0, swap_max: 1})
	assert json2.encode(changes?) == '{"memory_high":5,"memory_max":0,"swap_max":1}'
	missing := ProcessGroupSample{...after, report: ProcessGroupReport{...initial, pressure_events: none}}
	assert process_group_delta(before, missing)!.pressure_events == none
	rolled_back := ProcessGroupSample{
		...after
		report: ProcessGroupReport{...initial, pressure_events: GroupPressureEvents{cpu_throttles: 9}}
	}
	if _ := process_group_delta(before, rolled_back) {
		assert false, 'accepted a pressure event counter rollback'
	}
}

fn test_group_interval_limits_operands() ! {
	first_pid, first_seconds := parse_process_group_interval(['3', '1'])!
	last_pid, last_seconds := parse_process_group_interval(['3', '10'])!
	assert first_pid == 3 && first_seconds == 1
	assert last_pid == 3 && last_seconds == 10
	for args in [['3'], ['0', '1'], ['3', '0'], ['3', '11'], ['3', '1.5'], ['3', '1', '/tmp']] {
		if _, _ := parse_process_group_interval(args) {
			assert false, 'accepted ${args}'
		}
	}
}
