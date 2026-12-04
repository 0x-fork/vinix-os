// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.activitygroupio

const process_group_memory_syntax = 'process-group-memory-json PID'

struct ProcessGroupMemory {
	version            int = 1
	pid                int
	cgroup             string
	current_bytes      ?u64
	peak_bytes         ?u64
	anonymous_bytes    ?u64
	kernel_bytes       ?u64
	memory_high        ?GroupMemoryLimit
	memory_max         ?GroupMemoryLimit
	memory_high_events ?u64
	memory_max_events  ?u64
	swap_bytes         ?u64
	swap_max           ?GroupMemoryLimit
	swap_max_events    ?u64
	oom_events         ?u64
	oom_kill_targets   ?u64
	oom_policy         ?string
}

struct GroupMemoryLimit {
	bytes     ?u64
	unlimited bool
}

fn group_memory_limit(value ?u64) ?GroupMemoryLimit {
	bytes := value?
	return if bytes == max_u64 {
		GroupMemoryLimit{ unlimited: true }
	} else {
		GroupMemoryLimit{ bytes: bytes }
	}
}

fn group_memory_oom_policy(directory int, device u64, buffer &u8) ?string {
	policy := activitygroupio.memory_oom_policy(directory, device, buffer)?
	return match policy {
		.largest_process { 'largest_process' }
		.whole_group { 'whole_group' }
	}
}

fn process_group_memory_at(pid int, directory int, binding ProcessGroupBinding) ProcessGroupMemory {
	mut buffer := [768]u8{}
	// Reading memory.stat refreshes the group's charges before the pressure snapshot.
	breakdown := activitygroupio.memory_breakdown(directory, binding.device, &buffer[0])
	pressure := activitygroupio.pressure_snapshot(directory, binding.device, &buffer[0]) or {
		activitygroupio.PressureSnapshot{}
	}
	swap := activitygroupio.swap_snapshot(directory, binding.device, binding.path == '/', &buffer[0])
	oom := activitygroupio.memory_oom_events(directory, binding.device, &buffer[0])
	return ProcessGroupMemory{
		pid:                pid
		cgroup:             binding.path.clone()
		current_bytes:      pressure.memory_bytes
		peak_bytes:         pressure.memory_peak_bytes
		anonymous_bytes:    breakdown.anonymous_bytes
		kernel_bytes:       breakdown.kernel_bytes
		memory_high:        group_memory_limit(pressure.memory.high_bytes)
		memory_max:         group_memory_limit(pressure.memory.max_bytes)
		memory_high_events: pressure.memory.high_events
		memory_max_events:  pressure.memory.max_events
		swap_bytes:         swap.bytes
		swap_max:           group_memory_limit(swap.max_bytes)
		swap_max_events:    pressure.swap_limit_events
		oom_events:         oom.events
		oom_kill_targets:   oom.kill_targets
		oom_policy:         group_memory_oom_policy(directory, binding.device, &buffer[0])
	}
}

fn read_process_group_memory(args []string) !ProcessGroupMemory {
	if args.len != 1 { return error('usage: vinix-diagnostics ${process_group_memory_syntax}') }
	pid := positive_id(args[0])!
	process := capture_process_io(pid)!
	binding := read_group_binding(pid, process.identity)!
	defer { release_task_bytes(binding.path.str, u32(binding.path.len)) }
	bound := find_bound_group_directory(binding)!
	defer { C.close(bound.fd) }
	memory := process_group_memory_at(pid, bound.fd, binding)
	verify_group_target(pid, process.identity, binding, 'during group memory inspection') or {
		release_task_bytes(memory.cgroup.str, u32(memory.cgroup.len))
		return err
	}
	return memory
}
