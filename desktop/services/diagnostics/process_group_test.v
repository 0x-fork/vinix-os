// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import os
import rand

fn test_group_binding_rejects_stale_identity_and_uncanonical_paths() {
	binding := parse_group_binding('42 17 900\n0::/services/batch window\n', 42) or { panic('missing binding') }
	defer { unsafe { binding.path.free() } }
	assert binding == ProcessGroupBinding{17, 900, '/services/batch window'}
	assert parse_group_binding('42 17 900\n0::/services\n', 41) == none
	for invalid in ['42 0 900\n0::/batch\n', '42 17 900\n1::/batch\n', '42 17 900\n0::/batch',
		'42 17 900\n0::/../batch\n', '42 17 900\n0::/batch/\n', '42 17 900\n0::/a\nb\n',
		'42 17 900\n0::/batch\n0::/other\n'] {
		assert parse_group_binding(invalid, 42) == none
	}
}

fn test_group_mount_and_count_decoding() {
	mount := group_mount_point('39 1 0:3 / /sys/group\\040watch\\134x rw - cgroup2 none rw') or {
		panic('missing cgroup2 mount')
	}
	defer { unsafe { mount.free() } }
	assert mount == '/sys/group watch\\x'
	assert group_mount_point('39 1 0:3 / /sys/group rw - ext2 none rw') == none
	assert group_mount_point('39 1 0:3 / /sys/group\\000x rw - cgroup2 none rw') == none
	counts := parse_group_counts('direct 0\nsubtree 2\n') or { panic('missing group count') }
	assert counts == GroupProcessCounts{0, 2}
	for invalid in ['direct 3\nsubtree 2\n', 'direct 1\nsubtree 2', 'direct 1\nsubtree 2\nextra\n',
		'direct 18446744073709551616\nsubtree 2\n'] {
		assert parse_group_counts(invalid) == none
	}
}

fn test_group_directory_must_match_the_count_file_identity() ! {
	workspace := os.join_path(os.temp_dir(), 'vinix-group-report-${rand.uuid_v4()}')
	os.mkdir(workspace)!
	defer { os.rmdir_all(workspace) or {} }
	file := os.join_path(workspace, 'cgroup.vinix.processes')
	os.write_file(file, 'direct 1\nsubtree 2\n')!
	info := os.stat(file)!
	binding := ProcessGroupBinding{u64(info.dev), u64(info.inode), '/batch'}
	assert open_bound_group_directory(workspace, ProcessGroupBinding{ ...binding, inode: binding.inode + 1 }) == none
	assert open_bound_group_directory(workspace, ProcessGroupBinding{ ...binding, device: binding.device + 1 }) == none
}
