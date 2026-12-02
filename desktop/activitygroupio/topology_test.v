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
	os.write_file(path, 'populated 1\nfrozen 0\n')!
	assert effective_freeze(directory, device, &buffer[0]) == ?bool(false)
	assert effective_freeze(directory, device + 1, &buffer[0]) == none
	os.write_file(path, 'frozen 1\npopulated 0\nother_event 2\n')!
	assert effective_freeze(directory, device, &buffer[0]) == ?bool(true)
	for invalid in ['', 'populated 0\n', 'frozen\n', 'frozen \n', 'frozen 2\n',
		'frozen 01\n', 'frozen  1\n', 'frozen 1 extra\n', 'frozen 1\r\n', 'frozen 1',
		'frozen 1\nother_event', 'frozen 0\nfrozen 1\n']! {
		os.write_file(path, invalid)!
		assert effective_freeze(directory, device, &buffer[0]) == none
	}
	os.write_file(path, 'frozen 1\n' + 'x'.repeat(buffer.len) + '\n')!
	assert effective_freeze(directory, device, &buffer[0]) == none
	os.rm(path)!
	other := root + '/other'
	os.write_file(other, 'frozen 1\n')!
	os.symlink(other, path)!
	assert effective_freeze(directory, device, &buffer[0]) == none
}
