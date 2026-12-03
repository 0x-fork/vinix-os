// SPDX-License-Identifier: GPL-2.0-or-later
module main

import desktop.activitygroupio
import os

fn test_thread_directory_inventory_is_sorted_and_bounded() ! {
	root := os.join_path(os.temp_dir(), 'vinix-threads-${os.getpid()}')
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	directory := root + '/14/task'
	os.mkdir_all(directory)!
	for tid in ['27', '14', '16'] { os.mkdir(directory + '/' + tid)! }
	fd := activitygroupio.open_directory(root)
	assert fd >= 0
	defer { C.close(fd) }
	assert read_thread_ids(fd, '14', 14, 3)! == [14, 16, 27]

	assert_thread_list_error(fd, 14, 2, 'membership changed')!
	assert_thread_list_error(fd, 15, 3, 'membership changed')!
	os.mkdir(directory + '/014')!
	assert_thread_list_error(fd, 14, 4, 'duplicate')!
	os.mkdir(directory + '/invalid')!
	assert_thread_list_error(fd, 14, 5, 'invalid procfs')!
	os.rmdir(directory + '/014')!
	os.rmdir(directory + '/invalid')!

	for tid in 100 .. 100 + max_process_threads - 3 { os.mkdir(directory + '/${tid}')! }
	assert read_thread_ids(fd, '14', 14, max_process_threads)!.len == max_process_threads
	os.mkdir(directory + '/700')!
	assert_thread_list_error(fd, 14, max_process_threads, 'exceeds 128')!
}

fn assert_thread_list_error(fd int, pid int, count int, message string) ! {
	if _ := read_thread_ids(fd, '14', pid, count) {
		assert false, 'unexpected thread directory result'
	} else {
		assert err.msg().contains(message), err.msg()
	}
}
