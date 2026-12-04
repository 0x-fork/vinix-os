// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import json2
import os

#include <sys/mount.h>

struct ObservedGroupPlacement {
	version                 int @[required]
	pid                     int @[required]
	cgroup                  string @[required]
	configured_cpus         ?string
	effective_cpus          ?string
	configured_memory_nodes ?string
	effective_memory_nodes  ?string
	available_controllers   ?string
	enabled_controllers     ?string
}

fn expected_nested_placement(pid int) ObservedGroupPlacement {
	return ObservedGroupPlacement{
		version:                 1
		pid:                     pid
		cgroup:                  '/batch/nested'
		configured_cpus:         ''
		effective_cpus:          '0-0'
		configured_memory_nodes: '0'
		effective_memory_nodes:  '0'
		available_controllers:   'memory'
		enabled_controllers:     ''
	}
}

fn verify_group_placement(executable string, args []string, expected ObservedGroupPlacement) ! {
	result := run(executable, args)
	if result.exit_code != 0 { return error('group placement command failed: ${result.output}') }
	observed := json2.decode[ObservedGroupPlacement](result.output, strict: true)!
	if observed != expected { return error('group placement did not match the fixture: ${result.output}') }
}

fn check_group_placement(target int, nested int) ! {
	group_control(report_batch + '/cpuset.cpus', '0-0')!
	group_control(report_batch + '/nested/cpuset.mems', '0')!
	group_control(report_batch + '/cgroup.subtree_control', '+memory')!
	available := os.read_file(report_batch + '/cgroup.controllers')!.trim_space()
	if 'memory' !in available.fields() { return error('fixture is missing the memory controller') }
	verify_group_placement(program, ['process-group-placement-json', target.str()], ObservedGroupPlacement{
		version:                 1
		pid:                     target
		cgroup:                  '/batch'
		configured_cpus:         '0-0'
		effective_cpus:          '0-0'
		configured_memory_nodes: ''
		effective_memory_nodes:  '0'
		available_controllers:   available
		enabled_controllers:     'memory'
	})!
	args := ['process-group-placement-json', nested.str()]
	expected := expected_nested_placement(nested)
	verify_group_placement(program, args, expected)!
	for control in ['cpuset.cpus.effective', 'cgroup.controllers']! {
		// Both nodes are on the cgroup filesystem, so the device number alone
		// cannot detect this nested mount.
		source := report_batch + '/' + control
		destination := report_batch + '/nested/' + control
		if C.mount(source.str, destination.str, unsafe { nil }, u64(C.MS_BIND), unsafe { nil }) != 0 {
			return error('could not bind replacement ${control}: errno ${C.errno}')
		}
		defer { C.umount2(destination.str, 0) }
		missing := if control == 'cpuset.cpus.effective' {
			ObservedGroupPlacement{ ...expected, effective_cpus: none }
		} else {
			ObservedGroupPlacement{ ...expected, available_controllers: none }
		}
		verify_group_placement(program, args, missing)!
	}
	verify_group_placement(program, args, expected)!
	group_control(report_batch + '/cgroup.subtree_control', '-memory')!
	verify_group_placement(program, args, ObservedGroupPlacement{ ...expected, available_controllers: '' })!
	group_control(report_batch + '/cgroup.subtree_control', '+memory')!
}
