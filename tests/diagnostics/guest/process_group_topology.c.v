// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import json2
import os

#include <sys/mount.h>

struct ObservedTopologyLimit {
	value     ?u64
	unlimited bool @[required]
}

struct ObservedGroupTopology {
	version          int    @[required]
	pid              int    @[required]
	cgroup           string @[required]
	descendants      ?u64
	max_descendants  ?ObservedTopologyLimit
	max_depth        ?ObservedTopologyLimit
	populated        ?bool
	freeze_requested ?bool
	frozen           ?bool
}

fn verify_group_topology(result os.Result, expected ObservedGroupTopology) ! {
	if result.exit_code != 0 { return error('group topology command failed: ${result.output}') }
	observed := json2.decode[ObservedGroupTopology](result.output, strict: true)!
	if observed != expected {
		return error('group topology did not match the fixture: ${result.output}')
	}
}

fn expected_nested_topology(nested int) ObservedGroupTopology {
	return ObservedGroupTopology{
		version:          1
		pid:              nested
		cgroup:           '/batch/nested'
		descendants:      0
		max_descendants:  ObservedTopologyLimit{ value: 0, unlimited: false }
		max_depth:        ObservedTopologyLimit{ unlimited: true }
		populated:        true
		freeze_requested: false
		frozen:           false
	}
}

fn verify_group_topology_substitution(control string, args []string, expected ObservedGroupTopology) ! {
	// The substituted file is from the same cgroup filesystem as the target.
	source := report_batch + '/' + control
	destination := report_batch + '/nested/' + control
	if C.mount(source.str, destination.str, unsafe { nil }, u64(C.MS_BIND), unsafe { nil }) != 0 {
		return error('could not bind replacement ${control}: errno ${C.errno}')
	}
	defer { C.umount2(destination.str, 0) }
	verify_group_topology(run(program, args), expected)!
}

fn check_group_topology(target int, nested int) ! {
	empty := report_batch + '/empty'
	os.mkdir(empty)!
	defer { os.rmdir(empty) or {} }
	group_control(report_batch + '/cgroup.max.descendants', '4')!
	group_control(report_batch + '/cgroup.max.depth', '1')!
	group_control(report_batch + '/nested/cgroup.max.descendants', '0')!
	parent := ObservedGroupTopology{
		...expected_nested_topology(target)
		cgroup:          '/batch'
		descendants:     2
		max_descendants: ObservedTopologyLimit{ value: 4, unlimited: false }
		max_depth:       ObservedTopologyLimit{ value: 1, unlimited: false }
	}
	parent_args := ['process-group-topology-json', target.str()]
	child_args := ['process-group-topology-json', nested.str()]
	child := expected_nested_topology(nested)
	verify_group_topology(run(program, parent_args), parent)!
	verify_group_topology(run(program, child_args), child)!

	freeze := report_batch + '/cgroup.freeze'
	group_control(freeze, '1')!
	defer { group_control(freeze, '0') or {} }
	verify_group_topology(run(program, parent_args), ObservedGroupTopology{
		...parent
		freeze_requested: true
		frozen:           true
	})!
	inherited := ObservedGroupTopology{ ...child, frozen: true }
	verify_group_topology(run(program, child_args), inherited)!
	verify_group_topology_substitution('cgroup.freeze', child_args, ObservedGroupTopology{ ...inherited, freeze_requested: none })!
	verify_group_topology_substitution('cgroup.events', child_args, ObservedGroupTopology{ ...inherited, populated: none, frozen: none })!
	verify_group_topology_substitution('cgroup.stat', child_args, ObservedGroupTopology{ ...inherited, descendants: none })!
	verify_group_topology_substitution('cgroup.max.depth', child_args, ObservedGroupTopology{ ...inherited, max_depth: none })!
	group_control(freeze, '0')!
	verify_group_topology(run(program, parent_args), parent)!
	verify_group_topology(run(program, child_args), child)!
}
