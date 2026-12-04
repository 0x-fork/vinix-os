// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.activitygroupio
import io.util
import json2
import os

fn test_process_group_memory_reports_verified_values_and_independent_absence() ! {
	root := util.temp_dir(path: os.real_path(os.temp_dir()), pattern: 'vinix-group-memory-*')!
	defer { os.rmdir_all(root) or {} }
	pressure := 'memory_current 8192\nmemory_peak 16384\nmemory_high 32768\nmemory_max ${max_u64}\nmemory_high_events 4\nmemory_max_events 0\nswap_max_events 2\n'
	os.write_file(root + '/resource.pressure', pressure)!
	os.write_file(root + '/memory.stat', 'anon 4096\nkernel 4096\n')!
	os.write_file(root + '/memory.swap.current', '0\n')!
	os.write_file(root + '/memory.swap.max', '0\n')!
	os.write_file(root + '/memory.events', 'oom 3\noom_kill 5\n')!
	os.write_file(root + '/memory.oom.group', '1\n')!
	directory := activitygroupio.open_directory(root)
	assert directory >= 0
	defer { C.close(directory) }
	binding := ProcessGroupBinding{ device: u64(os.stat(root)!.dev), inode: 8091, path: '/batch' }
	memory := process_group_memory_at(42, directory, binding)
	defer { unsafe { memory.cgroup.free() } }
	assert memory == ProcessGroupMemory{
		pid:                42
		cgroup:             '/batch'
		current_bytes:      8192
		peak_bytes:         16384
		anonymous_bytes:    4096
		kernel_bytes:       4096
		memory_high:        GroupMemoryLimit{ bytes: 32768 }
		memory_max:         GroupMemoryLimit{ unlimited: true }
		memory_high_events: 4
		memory_max_events:  0
		swap_bytes:         0
		swap_max:           GroupMemoryLimit{ bytes: 0 }
		swap_max_events:    2
		oom_events:         3
		oom_kill_targets:   5
		oom_policy:         'whole_group'
	}
	os.write_file(root + '/memory.swap.current', '1048576\n')!
	os.write_file(root + '/memory.swap.max', 'max\n')!
	swapped := process_group_memory_at(42, directory, binding)
	defer { unsafe { swapped.cgroup.free() } }
	assert swapped.swap_bytes == ?u64(1048576)
	assert swapped.swap_max == ?GroupMemoryLimit(GroupMemoryLimit{ unlimited: true })
	os.write_file(root + '/memory.swap.current', '0\n')!
	os.rm(root + '/memory.swap.max')!
	os.write_file(root + '/memory.oom.group', '2\n')!
	missing := process_group_memory_at(42, directory, binding)
	defer { unsafe { missing.cgroup.free() } }
	assert missing == ProcessGroupMemory{ ...memory, swap_max: none, oom_policy: none }
	encoded := json2.encode(missing)
	defer { unsafe { encoded.free() } }
	assert !encoded.contains('"swap_max":') && !encoded.contains('"oom_policy":')
	assert encoded.contains('"swap_bytes":0')
	assert encoded.contains('"memory_max":{"unlimited":true}')
	assert !encoded.contains(max_u64.str())
	global := process_group_memory_at(42, directory, ProcessGroupBinding{ ...binding, path: '/' })
	defer { unsafe { global.cgroup.free() } }
	assert global.swap_bytes == none && global.swap_max == none
}
