// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.activitygroupio

const process_group_placement_syntax = 'process-group-placement-json PID'

struct ProcessGroupPlacement {
	version                 int = 1
	pid                     int
	cgroup                  string
	configured_cpus         ?string
	effective_cpus          ?string
	configured_memory_nodes ?string
	effective_memory_nodes  ?string
	available_controllers   ?string
	enabled_controllers     ?string
}

fn (placement &ProcessGroupPlacement) release() {
	release_task_bytes(placement.cgroup.str, u32(placement.cgroup.len))
	for field in [placement.configured_cpus, placement.effective_cpus,
		placement.configured_memory_nodes, placement.effective_memory_nodes,
		placement.available_controllers, placement.enabled_controllers]! {
		if value := field {
			// The cgroup readers return a string literal for verified empty lists.
			if value.len > 0 { release_task_bytes(value.str, u32(value.len)) }
		}
	}
}

fn process_group_placement_at(pid int, directory int, binding ProcessGroupBinding) ProcessGroupPlacement {
	mut buffer := [group_path_limit]u8{}
	return ProcessGroupPlacement{
		pid:                     pid
		cgroup:                  binding.path.clone()
		configured_cpus:         activitygroupio.configured_cpus(directory, binding.device, &buffer[0], buffer.len)
		effective_cpus:          activitygroupio.effective_cpus(directory, binding.device, &buffer[0], buffer.len)
		configured_memory_nodes: activitygroupio.configured_memory_nodes(directory, binding.device, &buffer[0], buffer.len)
		effective_memory_nodes:  activitygroupio.effective_memory_nodes(directory, binding.device, &buffer[0], buffer.len)
		available_controllers:   activitygroupio.available_controllers(directory, binding.device, &buffer[0])
		enabled_controllers:     activitygroupio.enabled_controllers(directory, binding.device, &buffer[0])
	}
}

fn read_process_group_placement(args []string) !ProcessGroupPlacement {
	if args.len != 1 { return error('usage: vinix-diagnostics ${process_group_placement_syntax}') }
	pid := positive_id(args[0])!
	process := capture_process_io(pid)!
	binding := read_group_binding(pid, process.identity)!
	defer { release_task_bytes(binding.path.str, u32(binding.path.len)) }
	bound := find_bound_group_directory(binding)!
	defer { C.close(bound.fd) }
	placement := process_group_placement_at(pid, bound.fd, binding)
	verify_group_target(pid, process.identity, binding, 'during placement inspection') or {
		placement.release()
		return err
	}
	return placement
}
