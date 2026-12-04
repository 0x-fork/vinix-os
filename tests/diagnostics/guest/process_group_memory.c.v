// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import json2
import os

#include <sys/mount.h>

const diagnostic_memory_high = u64(32 * 1024 * 1024)

struct ObservedMemoryLimit {
	bytes     ?u64
	unlimited bool @[required]
}

struct ObservedGroupMemory {
	version            int    @[required]
	pid                int    @[required]
	cgroup             string @[required]
	current_bytes      ?u64
	peak_bytes         ?u64
	anonymous_bytes    ?u64
	kernel_bytes       ?u64
	memory_high        ?ObservedMemoryLimit
	memory_max         ?ObservedMemoryLimit
	memory_high_events ?u64
	memory_max_events  ?u64
	swap_bytes         ?u64
	swap_max           ?ObservedMemoryLimit
	swap_max_events    ?u64
	oom_events         ?u64
	oom_kill_targets   ?u64
	oom_policy         ?string
}

fn verify_group_memory(result os.Result, pid int, substituted string) !ObservedGroupMemory {
	if result.exit_code != 0 {
		return error('process group memory command failed: ${result.output}')
	}
	view := json2.decode[ObservedGroupMemory](result.output, strict: true)!
	if view.version != 1 || view.pid != pid || view.cgroup != '/batch'
		|| view.anonymous_bytes == none || view.kernel_bytes == none || view.swap_bytes != ?u64(0)
		|| view.oom_events != ?u64(0) || view.oom_kill_targets != ?u64(0) {
		return error('process group memory output missed independently verified values: ${result.output}')
	}
	swap_max := if substituted == 'memory.swap.max' {
		?ObservedMemoryLimit(none)
	} else {
		?ObservedMemoryLimit(ObservedMemoryLimit{ bytes: 0, unlimited: false })
	}
	policy := if substituted == 'memory.oom.group' { ?string(none) } else { ?string('whole_group') }
	if view.swap_max != swap_max || view.oom_policy != policy {
		return error('process group memory output included a substituted or incorrect control: ${result.output}')
	}
	if substituted == 'resource.pressure' {
		if view.current_bytes != none || view.peak_bytes != none || view.memory_high != none
			|| view.memory_max != none || view.memory_high_events != none || view.memory_max_events != none
			|| view.swap_max_events != none {
			return error('process group memory report trusted a replacement pressure file')
		}
	} else {
		current := view.current_bytes or { return error('current memory is missing') }
		high := ObservedMemoryLimit{ bytes: diagnostic_memory_high, unlimited: false }
		if current == 0 || (view.peak_bytes or { current }) < current || view.memory_high != ?ObservedMemoryLimit(high)
			|| view.memory_max != ?ObservedMemoryLimit(ObservedMemoryLimit{ unlimited: true })
			|| view.memory_high_events != ?u64(0) || view.memory_max_events != ?u64(0)
			|| view.swap_max_events != ?u64(0) {
			return error('process group memory report missed its staged usage or limits: ${result.output}')
		}
	}
	return view
}

fn check_group_memory(target int) ! {
	group_control(report_batch + '/memory.high', diagnostic_memory_high.str())!
	group_control(report_batch + '/memory.max', 'max')!
	group_control(report_batch + '/memory.swap.max', '0')!
	group_control(report_batch + '/memory.oom.group', '1')!
	args := ['process-group-memory-json', target.str()]
	view := verify_group_memory(run(program, args), target, '')!
	current := view.current_bytes or { return error('current memory is missing') }
	anonymous := view.anonymous_bytes or { return error('anonymous memory is missing') }
	kernel := view.kernel_bytes or { return error('kernel memory is missing') }
	pressure := os.read_file(report_batch + '/resource.pressure')!.split_into_lines()
	stat := os.read_file(report_batch + '/memory.stat')!.split_into_lines()
	peak_lines := pressure.filter(it.starts_with('memory_peak '))
	expected_peak := if peak_lines.len == 1 {
		?u64(peak_lines[0].all_after(' ').u64())
	} else {
		none
	}
	if peak_lines.len > 1 || view.peak_bytes != expected_peak || 'memory_current ${current}' !in pressure
		|| 'anon ${anonymous}' !in stat || 'kernel ${kernel}' !in stat {
		return error('process group memory output ${json2.encode(view)} disagrees with pressure ${pressure} or memory.stat ${stat}')
	}
	if peak := expected_peak {
		report('HWTEST INFO process-group-memory matched the published peak ${peak}')
	} else {
		report('HWTEST INFO process-group-memory omitted the unavailable peak')
	}
	for control in ['resource.pressure', 'memory.swap.max', 'memory.oom.group']! {
		source := report_batch + '/nested/' + control
		destination := report_batch + '/' + control
		if C.mount(source.str, destination.str, unsafe { nil }, u64(C.MS_BIND), unsafe { nil }) != 0 {
			return error('could not bind replacement ${control}: errno ${C.errno}')
		}
		defer { C.umount2(destination.str, 0) }
		verify_group_memory(run(program, args), target, control)!
	}
	verify_group_memory(run(program, args), target, '')!
}
