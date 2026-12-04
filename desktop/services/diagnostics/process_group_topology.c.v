// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.activitygroupio

const process_group_topology_syntax = 'process-group-topology-json PID'

struct ProcessGroupTopology {
	version          int = 1
	pid              int
	cgroup           string
	descendants      ?u64
	max_descendants  ?GroupTopologyLimit
	max_depth        ?GroupTopologyLimit
	populated        ?bool
	freeze_requested ?bool
	frozen           ?bool
}

struct GroupTopologyLimit {
	value     ?u64
	unlimited bool
}

fn group_topology_limit(value ?u64) ?GroupTopologyLimit {
	count := value?
	return if count == max_u64 {
		GroupTopologyLimit{ unlimited: true }
	} else {
		GroupTopologyLimit{ value: count }
	}
}

fn process_group_topology_at(pid int, directory int, binding ProcessGroupBinding) ProcessGroupTopology {
	mut buffer := [256]u8{}
	limits := activitygroupio.topology_limits(directory, binding.device, &buffer[0])
	events := activitygroupio.group_events(directory, binding.device, &buffer[0])
	return ProcessGroupTopology{
		pid:              pid
		cgroup:           binding.path.clone()
		descendants:      activitygroupio.descendant_groups(directory, binding.device, &buffer[0])
		max_descendants:  group_topology_limit(limits.max_descendants)
		max_depth:        group_topology_limit(limits.max_depth)
		populated:        events.populated
		freeze_requested: activitygroupio.local_freeze(directory, binding.device, &buffer[0])
		frozen:           events.frozen
	}
}

fn read_process_group_topology(args []string) !ProcessGroupTopology {
	if args.len != 1 { return error('usage: vinix-diagnostics ${process_group_topology_syntax}') }
	pid := positive_id(args[0])!
	process := capture_process_io(pid)!
	binding := read_group_binding(pid, process.identity)!
	defer { release_task_bytes(binding.path.str, u32(binding.path.len)) }
	bound := find_bound_group_directory(binding)!
	defer { C.close(bound.fd) }
	report := process_group_topology_at(pid, bound.fd, binding)
	verify_group_target(pid, process.identity, binding, 'during group topology inspection') or {
		release_task_bytes(report.cgroup.str, u32(report.cgroup.len))
		return err
	}
	return report
}
