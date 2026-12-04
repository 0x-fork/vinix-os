// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.activitygroupio
import json2
import time

@[c: 'pipe']
fn C.pressure_test_pipe(&i32) int

fn test_group_pressure_poll_verifies_readiness_and_respects_deadline() ! {
	mut fds := [2]i32{}
	assert C.pressure_test_pipe(&fds[0]) == 0
	defer { C.close(fds[0]) }
	mut writer := fds[1]
	defer { if writer >= 0 { C.close(writer) } }
	started := time.sys_mono_now()
	assert !poll_group_pressure(fds[0], started, started + u64(time.second))!
	assert time.sys_mono_now() - started >= 900 * u64(time.millisecond)
	assert C.write(writer, c'X', 1) == 1
	now := time.sys_mono_now()
	assert poll_group_pressure(fds[0], now, now + u64(time.second))!
	assert !poll_group_pressure(fds[0], started, started + u64(time.second))!
	mut byte := u8(0)
	assert C.read(fds[0], &byte, 1) == 1 && byte == `X`
	C.close(writer)
	writer = -1
	if _ := poll_group_pressure(fds[0], now, time.sys_mono_now() + u64(time.second)) {
		assert false, 'accepted a closed event source'
	}
}

fn test_group_pressure_observation_limits_updates_and_duration() ! {
	pid, seconds, limit := parse_group_pressure_observation_args(['5', '30', '32'], group_pressure_observe_syntax)!
	assert pid == 5 && seconds == 30 && limit == max_group_pressure_updates
	for invalid in [['5', '1'], ['5', '0', '1'], ['5', '31', '1'], ['5', '1', '-1'],
		['5', '1', '0'], ['5', '1', '33'], ['5', '1', '--system'], ['5', '1', '1', '/tmp']] {
		if _, _, _ := parse_group_pressure_observation_args(invalid, group_pressure_observe_syntax) {
			assert false, 'accepted ${invalid}'
		}
	}
}

fn test_group_pressure_wait_limits_operands() ! {
	pid, seconds := parse_group_pressure_args(['5', '30'])!
	assert pid == 5 && seconds == 30
	for invalid in [['5'], ['0', '3'], ['five', '3'], ['5', '0'], ['5', '31'], ['5', '1', '/tmp']] {
		if _, _ := parse_group_pressure_args(invalid) {
			assert false, 'accepted ${invalid}'
		}
	}
}

fn test_group_pressure_resource_matches_only_its_own_controller_fields() ! {
	buffer := activitygroupio.PressureSnapshot{
		memory_bytes: u64(20)
		memory_peak_bytes: u64(25)
		memory: activitygroupio.MemoryControls{high_bytes: u64(100)}
		swap_limit_events: u64(0)
		summary: activitygroupio.PressureSummary{}
	}
	initial := activitygroupio.PressureNotice{
		generation: 1
		pressure: buffer
		swap_bytes: u64(0)
		tasks: u64(3)
		task_limit: u64(8)
		task_denials: u64(0)
	}
	cases := {
		'memory': activitygroupio.PressureNotice{
			...initial
			pressure: activitygroupio.PressureSnapshot{
				...buffer
				summary: activitygroupio.PressureSummary{memory: .warning}
			}
		}
		'swap': activitygroupio.PressureNotice{
			...initial
			pressure: activitygroupio.PressureSnapshot{...buffer, swap_limit_events: u64(1)}
		}
		'cpu': activitygroupio.PressureNotice{
			...initial
			pressure: activitygroupio.PressureSnapshot{
				...buffer
				summary: activitygroupio.PressureSummary{cpu_throttles: 1}
			}
		}
		'io': activitygroupio.PressureNotice{
			...initial
			pressure: activitygroupio.PressureSnapshot{
				...buffer
				summary: activitygroupio.PressureSummary{io_throttles: 1}
			}
		}
		'tasks': activitygroupio.PressureNotice{...initial, task_denials: u64(1)}
	}
	usage_only := activitygroupio.PressureNotice{
		...initial
		generation: 2
		pressure: activitygroupio.PressureSnapshot{...buffer, memory_bytes: u64(30), memory_peak_bytes: u64(30)}
		swap_bytes: u64(11)
		tasks: u64(4)
	}
	for name, _ in cases {
		resource := parse_group_pressure_resource(name)!
		assert !resource.changed(initial, usage_only)
		for changed, notice in cases {
			assert resource.changed(initial, notice) == (name == changed)
		}
	}
	assert GroupPressureResource.all.changed(initial, usage_only)
	for name in ['all', '', 'Memory', '--system', '/tmp'] {
		if _ := parse_group_pressure_resource(name) {
			assert false, 'accepted ${name}'
		}
	}
}

fn test_group_pressure_unfiltered_json_keeps_existing_shape() {
	assert !json2.encode(GroupPressureObservation{}).contains('"resource"')
	assert json2.encode(GroupPressureObservation{resource: .cpu}).contains('"resource":"cpu"')
}

fn test_group_pressure_export_counts_transitions_without_private_fields() {
	baseline := activitygroupio.PressureSnapshot{
		memory_bytes:      u64(123456)
		swap_limit_events: u64(0)
		summary:           activitygroupio.PressureSummary{}
	}
	first := activitygroupio.PressureNotice{
		generation:   8
		pressure:     activitygroupio.PressureSnapshot{
			...baseline
			swap_limit_events: u64(127)
			summary:           activitygroupio.PressureSummary{memory: .warning, io_throttles: 109}
		}
		task_denials: u64(115)
	}
	second := activitygroupio.PressureNotice{
		...first
		generation: 9
		pressure:   activitygroupio.PressureSnapshot{
			...first.pressure
			summary: activitygroupio.PressureSummary{memory: .critical, cpu_throttles: 163, io_throttles: 109}
		}
	}
	usage_only := activitygroupio.PressureNotice{
		...second
		generation: 12
		pressure:   activitygroupio.PressureSnapshot{...second.pressure, memory_bytes: u64(54321)}
	}
	observation := GroupPressureObservation{
		pid:        9876
		cgroup:     '/private'
		status:     'timeout'
		elapsed_ms: 1741
		initial:    activitygroupio.PressureNotice{generation: 4, pressure: baseline, task_denials: u64(0)}
		updates:    [GroupPressureUpdate{elapsed_ms: 51, snapshot: first},
			GroupPressureUpdate{elapsed_ms: 91, snapshot: second},
			GroupPressureUpdate{elapsed_ms: 151, snapshot: usage_only}]
	}
	assert json2.encode(observation.counts()) == '{"version":1,"status":"timeout","update_count":3,"memory_updates":2,"swap_updates":1,"cpu_updates":1,"io_updates":1,"task_updates":1}'
}
