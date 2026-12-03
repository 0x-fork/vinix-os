// SPDX-License-Identifier: GPL-2.0-or-later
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
