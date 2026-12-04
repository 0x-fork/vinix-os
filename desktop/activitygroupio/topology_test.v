// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module activitygroupio

import os

fn test_effective_freeze_requires_a_verified_complete_events_control() ! {
	root := os.join_path(os.temp_dir(), 'vinix-group-freeze-events-${os.getpid()}')
	os.mkdir(root)!
	defer { os.rmdir_all(root) or {} }
	directory := open_directory(root)
	assert directory >= 0
	defer { C.close(directory) }
	device := u64(os.stat(root)!.dev)
	path := root + '/cgroup.events'
	mut buffer := [128]u8{}
	assert effective_freeze(directory, device, &buffer[0]) == none
	assert group_events(directory, device, &buffer[0]) == GroupEvents{}
	os.write_file(path, 'populated 1\nfrozen 0\n')!
	assert group_events(directory, device, &buffer[0]) == GroupEvents{frozen: ?bool(false), populated: ?bool(true)}
	assert group_events(directory, device + 1, &buffer[0]) == GroupEvents{}
	os.write_file(path, 'frozen 1\npopulated 0\nother_event 2\n')!
	assert group_events(directory, device, &buffer[0]) == GroupEvents{frozen: ?bool(true), populated: ?bool(false)}
	for invalid in ['', 'populated 0\n', 'frozen\n', 'frozen \n', 'frozen 2\n',
		'frozen 01\n', 'frozen  1\n', 'frozen 1 extra\n', 'frozen 1\r\n', 'frozen 1',
		'frozen 1\nother_event', 'frozen 0\nfrozen 1\n']! {
		os.write_file(path, invalid)!
		assert effective_freeze(directory, device, &buffer[0]) == none
	}
	os.write_file(path, 'frozen 1\n' + 'x'.repeat(buffer.len) + '\n')!
	assert group_events(directory, device, &buffer[0]) == GroupEvents{}
	os.rm(path)!
	other := root + '/other'
	os.write_file(other, 'frozen 1\n')!
	os.symlink(other, path)!
	assert group_events(directory, device, &buffer[0]) == GroupEvents{}
}

fn test_group_event_fields_are_validated_independently() ! {
	root := os.join_path(os.temp_dir(), 'vinix-group-population-events-${os.getpid()}')
	os.mkdir(root)!
	defer { os.rmdir_all(root) or {} }
	directory := open_directory(root)
	assert directory >= 0
	defer { C.close(directory) }
	device := u64(os.stat(root)!.dev)
	path := root + '/cgroup.events'
	mut buffer := [128]u8{}
	for invalid in ['', 'populated\n', 'populated \n', 'populated 2\n',
		'populated 01\n', 'populated  1\n', 'populated 1 extra\n',
		'populated 1\r\n', 'populated 1\npopulated 0\n']! {
		os.write_file(path, 'frozen 1\n' + invalid)!
		assert group_events(directory, device, &buffer[0]) == GroupEvents{frozen: ?bool(true)}
	}
	os.write_file(path, 'populated 1\nfrozen unknown\n')!
	assert group_events(directory, device, &buffer[0]) == GroupEvents{populated: ?bool(true)}
	os.write_file(path, 'populated 1\nfrozen 0')!
	assert group_events(directory, device, &buffer[0]) == GroupEvents{}
}

fn test_controller_lists_require_independently_verified_complete_files() ! {
	root := os.join_path(os.temp_dir(), 'vinix-cgroup-controllers-${os.getpid()}')
	os.mkdir(root)!
	defer { os.rmdir_all(root) or {} }
	directory := open_directory(root)
	assert directory >= 0
	defer { C.close(directory) }
	device := u64(os.stat(root)!.dev)
	available_path := root + '/cgroup.controllers'
	enabled_path := root + '/cgroup.subtree_control'
	mut buffer := [128]u8{}
	assert available_controllers(directory, device, &buffer[0]) == none
	os.write_file(available_path, 'cpuset cpu io memory pids\n')!
	os.write_file(enabled_path, '\n')!
	available := available_controllers(directory, device, &buffer[0])?
	defer { unsafe { available.free() } }
	enabled := enabled_controllers(directory, device, &buffer[0])?
	assert available == 'cpuset cpu io memory pids'
	assert enabled == ''
	assert available_controllers(directory, device + 1, &buffer[0]) == none
	os.write_file(enabled_path, 'memory io\n')!
	for invalid in ['', 'cpu', ' cpu\n', 'cpu \n', 'cpu  io\n', 'cpu\tio\n', '+cpu\n',
		'cpu\nother\n', 'cpu\r\n', 'cpu cpu\n', 'a b c d e f g h i\n', 'x'.repeat(128) + '\n'] {
		os.write_file(available_path, invalid)!
		assert available_controllers(directory, device, &buffer[0]) == none
		subset := enabled_controllers(directory, device, &buffer[0])?
		assert subset == 'memory io'
		unsafe { subset.free() }
	}
	os.rm(available_path)!
	os.symlink(enabled_path, available_path)!
	assert available_controllers(directory, device, &buffer[0]) == none
}

fn test_effective_cpuset_lists_require_independently_verified_complete_files() ! {
	root := os.join_path(os.temp_dir(), 'vinix-cgroup-cpusets-${os.getpid()}')
	os.mkdir(root)!
	defer { os.rmdir_all(root) or {} }
	directory := open_directory(root)
	assert directory >= 0
	defer { C.close(directory) }
	device := u64(os.stat(root)!.dev)
	cpus := root + '/cpuset.cpus.effective'
	nodes := root + '/cpuset.mems.effective'
	mut buffer := [128]u8{}
	assert effective_cpus(directory, device, &buffer[0], buffer.len) == none
	os.write_file(cpus, '0-3,7,10-13\n')!
	os.write_file(nodes, '\n')!
	cpu_ids := effective_cpus(directory, device, &buffer[0], buffer.len)?
	defer { unsafe { cpu_ids.free() } }
	assert cpu_ids == '0-3,7,10-13'
	assert effective_memory_nodes(directory, device, &buffer[0], buffer.len)? == ''
	assert effective_cpus(directory, device + 1, &buffer[0], buffer.len) == none
	os.write_file(nodes, '0\n')!
	for invalid in ['', '0', ' 0\n', '0,\n', '0,,1\n', '0, 1\n', '0-\n', '-1\n',
		'1-0\n', '0-1-2\n', '0\r\n', '0\n1\n', '0\x00\n', '4294967296\n',
		'1-18446744073709551615\n', '0,'.repeat(64) + '0\n'] {
		os.write_file(cpus, invalid)!
		assert effective_cpus(directory, device, &buffer[0], buffer.len) == none
		node_ids := effective_memory_nodes(directory, device, &buffer[0], buffer.len)?
		assert node_ids == '0'
		unsafe { node_ids.free() }
	}
	os.rm(cpus)!
	os.symlink(nodes, cpus)!
	assert effective_cpus(directory, device, &buffer[0], buffer.len) == none
}

fn test_configured_cpuset_lists_distinguish_inheritance_from_missing_controls() ! {
	root := os.join_path(os.temp_dir(), 'vinix-cgroup-local-cpusets-${os.getpid()}')
	os.mkdir(root)!
	defer { os.rmdir_all(root) or {} }
	directory := open_directory(root)
	assert directory >= 0
	defer { C.close(directory) }
	device := u64(os.stat(root)!.dev)
	cpus := root + '/cpuset.cpus'
	nodes := root + '/cpuset.mems'
	mut buffer := [128]u8{}
	assert configured_cpus(directory, device, &buffer[0], buffer.len) == none
	os.write_file(cpus, '')!
	os.write_file(nodes, '\n')!
	assert configured_cpus(directory, device, &buffer[0], buffer.len)? == ''
	assert configured_memory_nodes(directory, device, &buffer[0], buffer.len)? == ''
	assert configured_cpus(directory, device + 1, &buffer[0], buffer.len) == none
	os.write_file(cpus, '0\n')!
	os.write_file(nodes, '0-2,5\n')!
	cpu_ids := configured_cpus(directory, device, &buffer[0], buffer.len)?
	node_ids := configured_memory_nodes(directory, device, &buffer[0], buffer.len)?
	defer {
		unsafe { cpu_ids.free() }
		unsafe { node_ids.free() }
	}
	assert cpu_ids == '0' && node_ids == '0-2,5'
	os.write_file(cpus, '2-1\n')!
	assert configured_cpus(directory, device, &buffer[0], buffer.len) == none
	os.rm(cpus)!
	os.symlink(nodes, cpus)!
	assert configured_cpus(directory, device, &buffer[0], buffer.len) == none
	verified_nodes := configured_memory_nodes(directory, device, &buffer[0], buffer.len)?
	defer { unsafe { verified_nodes.free() } }
	assert verified_nodes == node_ids
}
