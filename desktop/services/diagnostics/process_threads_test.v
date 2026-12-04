// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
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

fn test_thread_observation_requires_a_process_and_bounded_duration() ! {
	first_pid, shortest := parse_thread_observation(['14', '1'])!
	last_pid, longest := parse_thread_observation(['2147483647', '10'])!
	assert first_pid == 14 && shortest == 1
	assert last_pid == 2147483647 && longest == 10
	for args in [[]string{}, ['14'], ['14', '0'], ['14', '11'], ['0', '1'], ['14', '-1'],
		['14', '--thread', '15', '1'], ['14', '1', '--system']] {
		if _, _ := parse_thread_observation(args) { assert false, 'accepted invalid thread observation operands' }
	}
}

fn test_sleeping_runs_stay_separate_and_require_a_known_syscall() {
	mut first := SleepingSyscallRun{}
	mut second := SleepingSyscallRun{}
	first.include('sleeping', 0)
	second.include('sleeping', 0)
	assert first.longest == 1 && second.longest == 1
	first.include('sleeping', none)
	second.include('sleeping', 0)
	first.include('sleeping', 0)
	second.include('running', 0)
	assert first.longest == 1 && first.length == 1
	assert second.longest == 2 && second.length == 0
}
