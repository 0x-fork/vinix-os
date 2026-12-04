// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module activitygroupio

import os

fn test_pressure_notice_reads_generation_and_coalesced_state() ? {
	data := 'level warning\ngeneration 19\nmemory_current 0\nmemory_peak 4096\nswap_current 1024\npids_current 3\npids_max 7\npids_max_events 4\ncpu_throttled_events 5\nio_throttled_events 6\n'
	notice := parse_pressure_notice(data)?
	assert notice.generation == 19
	assert notice.pressure.summary?.memory == .warning
	assert notice.pressure.summary?.cpu_throttles == 5 && notice.pressure.summary?.io_throttles == 6
	assert notice.pressure.memory_bytes == ?u64(0) && notice.pressure.memory_peak_bytes == ?u64(4096)
	assert notice.swap_bytes == ?u64(1024) && notice.tasks == ?u64(3)
	assert notice.task_limit == ?u64(7) && notice.task_denials == ?u64(4)
	for invalid in [data + 'generation 20\n', data.replace('generation 19', 'generation 0'),
		data.replace('level warning', 'level unknown'), data.replace('io_throttled_events 6\n', ''),
		data.trim_right('\n')] {
		assert parse_pressure_notice(invalid) == none
	}
}

fn test_memory_breakdown_reads_only_verified_anonymous_and_kernel_fields() ! {
	root := os.join_path(os.temp_dir(), 'vinix-group-memory-breakdown-${os.getpid()}')
	os.mkdir(root)!
	defer { os.rmdir_all(root) or {} }
	directory := open_directory(root)
	assert directory >= 0
	defer { C.close(directory) }
	device := u64(os.stat(root)!.dev)
	mut buffer := [256]u8{}
	path := root + '/memory.stat'
	assert memory_breakdown(directory, device, &buffer[0]) == MemoryBreakdown{}
	assert !memory_breakdown_available(directory, device)
	os.write_file(path, 'file 9\nkernel 4096\nshmem 17\nanon 0\nanon_paged 7\n')!
	assert memory_breakdown(directory, device, &buffer[0]) == MemoryBreakdown{anonymous_bytes: u64(0), kernel_bytes: u64(4096)}
	assert memory_breakdown_available(directory, device)
	os.write_file(path, 'anon 18446744073709551615\nkernel 0\n')!
	assert memory_breakdown(directory, device, &buffer[0]) == MemoryBreakdown{anonymous_bytes: u64(max_u64), kernel_bytes: u64(0)}
	assert memory_breakdown(directory, device + 1, &buffer[0]) == MemoryBreakdown{}
	assert !memory_breakdown_available(directory, device + 1)
	for invalid in ['', 'anon -1\n', 'anon  1\n', 'anon 1\nanon 2\n', 'anon 1 extra\n',
		'anon 18446744073709551616\n', 'anon_paged 7\n']! {
		os.write_file(path, invalid + 'kernel 4\n')!
		assert memory_breakdown(directory, device, &buffer[0]) == MemoryBreakdown{kernel_bytes: u64(4)}
	}
	os.write_file(path, 'anon 9\nkernel -1\n')!
	assert memory_breakdown(directory, device, &buffer[0]) == MemoryBreakdown{anonymous_bytes: u64(9)}
	for invalid in ['anon 1\nkernel 2', 'anon 1\nkernel 2\n' + 'x'.repeat(buffer.len)] {
		os.write_file(path, invalid)!
		assert memory_breakdown(directory, device, &buffer[0]) == MemoryBreakdown{}
	}
	os.rename(path, root + '/foreign')!
	os.symlink(root + '/foreign', path)!
	assert memory_breakdown(directory, device, &buffer[0]) == MemoryBreakdown{}
	assert !memory_breakdown_available(directory, device)
}

fn test_pressure_snapshot_reports_optional_peak_without_reading_memory_peak() ! {
	root := os.join_path(os.temp_dir(), 'vinix-group-memory-peak-${os.getpid()}')
	os.mkdir(root)!
	defer { os.rmdir_all(root) or {} }
	path := root + '/resource.pressure'
	legacy_snapshot := 'level normal\nmemory_current 0\nmemory_high 1024\ncpu_throttled_events 2\nio_throttled_events 3\n'
	os.write_file(root + '/memory.peak', '8192\n')!
	os.write_file(path, legacy_snapshot)!
	directory := open_directory(root)
	assert directory >= 0
	defer { C.close(directory) }
	device := u64(os.stat(root)!.dev)
	mut buffer := [768]u8{}
	assert pressure_snapshot(directory, device, &buffer[0])?.memory_peak_bytes == none
	for invalid in ['memory_peak -1\n', 'memory_peak 0', 'memory_peak 1\nmemory_peak 2\n',
		'memory_peak 1 extra\n', 'memory_peak 18446744073709551616\n']! {
		os.write_file(path, legacy_snapshot + invalid)!
		snapshot := pressure_snapshot(directory, device, &buffer[0])
		if invalid.ends_with('\n') {
			assert snapshot?.memory_peak_bytes == none
			assert snapshot?.memory_bytes? == 0 && snapshot?.memory.high_bytes? == 1024
			assert snapshot?.summary?.cpu_throttles == 2
		} else {
			assert snapshot == none
		}
	}
	os.write_file(path, legacy_snapshot + 'memory_peak 0\n')!
	assert pressure_snapshot(directory, device, &buffer[0])?.memory_peak_bytes? == 0
	os.write_file(path, legacy_snapshot + 'memory_peak 18446744073709551615\n')!
	assert pressure_snapshot(directory, device, &buffer[0])?.memory_peak_bytes? == max_u64
	assert pressure_snapshot(directory, device + 1, &buffer[0]) == none
	os.rename(path, path + '.moved')!
	os.symlink(path + '.moved', path)!
	assert pressure_snapshot(directory, device, &buffer[0]) == none
}

fn test_pressure_snapshot_reads_swap_limit_denials_independently() ! {
	root := os.join_path(os.temp_dir(), 'vinix-group-swap-denials-${os.getpid()}')
	os.mkdir(root)!
	defer { os.rmdir_all(root) or {} }
	path := root + '/resource.pressure'
	directory := open_directory(root)
	assert directory >= 0
	defer { C.close(directory) }
	device := u64(os.stat(root)!.dev)
	mut buffer := [768]u8{}
	base := 'memory_current 4096\nswap_current 1024\n'
	for invalid in ['', 'swap_max_events -1\n', 'swap_max_events  1\n', 'swap_max_events 1 extra\n',
		'swap_max_events 1\nswap_max_events 2\n', 'swap_max_events 18446744073709551616\n']! {
		os.write_file(path, base + invalid)!
		snapshot := pressure_snapshot(directory, device, &buffer[0])?
		assert snapshot.memory_bytes? == 4096 && snapshot.swap_limit_events == none
	}
	os.write_file(path, base + 'swap_max_events 1')!
	assert pressure_snapshot(directory, device, &buffer[0]) == none
	os.write_file(path, base + 'swap_max_events 0\n')!
	assert pressure_snapshot(directory, device, &buffer[0])?.swap_limit_events? == 0
	os.write_file(path, base + 'swap_max_events 18446744073709551615\n')!
	assert pressure_snapshot(directory, device, &buffer[0])?.swap_limit_events? == max_u64
	assert pressure_snapshot(directory, device + 1, &buffer[0]) == none
	os.rename(path, path + '.moved')!
	os.symlink(path + '.moved', path)!
	assert pressure_snapshot(directory, device, &buffer[0]) == none
}

fn test_memory_oom_events_distinguish_zero_from_an_unavailable_field() {
	events := parse_memory_oom_events('low 0\nhigh 0\nmax 1\noom 0\noom_kill 2\noom_group_kill 0\n')
	assert events.events? == 0 && events.kill_targets? == 2
	for invalid in ['', 'oom -1\n', 'oom  1\n', 'oom 1\noom 2\n', 'oom 1 extra\n',
		'oom 18446744073709551616\n']! {
		part := parse_memory_oom_events(invalid + 'oom_kill 18446744073709551615\n')
		assert part.events == none && part.kill_targets? == max_u64
	}
	for invalid in ['', 'oom_kill \n', 'oom_kill 0\noom_kill 1\n', 'oom_kill 1\r\n',
		'oom_kill 18446744073709551616\n', 'oom_group_kill 4\n']! {
		part := parse_memory_oom_events('oom 2\n' + invalid)
		assert part.events? == 2 && part.kill_targets == none
	}
	assert parse_memory_oom_events('oom 0\noom_kill 0') == MemoryOomEvents{}
}

fn test_memory_oom_events_require_a_verified_complete_control() ! {
	root := os.join_path(os.temp_dir(), 'vinix-group-oom-${os.getpid()}')
	os.mkdir(root)!
	defer { os.rmdir_all(root) or {} }
	path := root + '/memory.events'
	device := u64(os.stat(root)!.dev)
	directory := open_directory(root)
	assert directory >= 0
	defer { C.close(directory) }
	mut buffer := [256]u8{}
	assert memory_oom_events(directory, device, &buffer[0]) == MemoryOomEvents{}
	os.write_file(path, 'oom 0\noom_kill 0\n')!
	zero := memory_oom_events(directory, device, &buffer[0])
	assert zero.events? == 0 && zero.kill_targets? == 0
	assert memory_oom_events(directory, device + 1, &buffer[0]) == MemoryOomEvents{}
	os.rename(path, path + '.moved')!
	os.symlink(path + '.moved', path)!
	assert memory_oom_events(directory, device, &buffer[0]) == MemoryOomEvents{}
	os.rm(path)!
	os.write_file(path, 'oom 5\noom_kill 4\n' + 'x'.repeat(buffer.len))!
	assert memory_oom_events(directory, device, &buffer[0]) == MemoryOomEvents{}
}

fn test_memory_oom_policy_requires_an_exact_verified_boolean_line() ! {
	root := os.join_path(os.temp_dir(), 'vinix-group-oom-policy-${os.getpid()}')
	os.mkdir(root)!
	defer { os.rmdir_all(root) or {} }
	path := root + '/memory.oom.group'
	device := u64(os.stat(root)!.dev)
	directory := open_directory(root)
	assert directory >= 0
	defer { C.close(directory) }
	mut buffer := [3]u8{}
	assert memory_oom_policy(directory, device, &buffer[0]) == none
	os.write_file(path, '0\n')!
	assert memory_oom_policy(directory, device, &buffer[0])? == .largest_process
	os.write_file(path, '1\n')!
	assert memory_oom_policy(directory, device, &buffer[0])? == .whole_group
	assert memory_oom_policy(directory, device + 1, &buffer[0]) == none
	for invalid in ['', '1', '2\n', '0 ', ' 0\n', '01\n', '+0\n', '1\r\n', '1\n0\n']! {
		os.write_file(path, invalid)!
		assert memory_oom_policy(directory, device, &buffer[0]) == none
	}
	os.write_file(path, '1\n')!
	os.rename(path, path + '.moved')!
	os.symlink(path + '.moved', path)!
	assert memory_oom_policy(directory, device, &buffer[0]) == none
}
