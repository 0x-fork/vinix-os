// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.activitygroupio
import io.util
import json2
import os

fn test_group_placement_preserves_empty_values_and_omits_unverified_controls() ! {
	root := util.temp_dir(path: os.real_path(os.temp_dir()), pattern: 'vinix-placement-*')!
	defer { os.rmdir_all(root) or {} }
	os.write_file(root + '/cpuset.cpus', '')!
	os.write_file(root + '/cpuset.cpus.effective', '0-3,7\n')!
	os.write_file(root + '/cpuset.mems', '2-1\n')!
	os.write_file(root + '/cpuset.mems.effective', '1,4-8\n')!
	os.write_file(root + '/cgroup.controllers', 'cpu memory\n')!
	os.write_file(root + '/cgroup.subtree_control', '\n')!
	directory := activitygroupio.open_directory(root)
	assert directory >= 0
	defer { C.close(directory) }
	placement := process_group_placement_at(42, directory, ProcessGroupBinding{
		device: u64(os.stat(root)!.dev)
		inode:  8091
		path:   '/fixture'
	})
	defer { placement.release() }
	assert placement.configured_cpus == ?string('')
	assert placement.effective_cpus == ?string('0-3,7')
	assert placement.configured_memory_nodes == none
	assert placement.effective_memory_nodes == ?string('1,4-8')
	assert placement.available_controllers == ?string('cpu memory')
	assert placement.enabled_controllers == ?string('')
	report := json2.encode(placement)
	defer { unsafe { report.free() } }
	assert report.contains('"configured_cpus":""')
	assert report.contains('"enabled_controllers":""')
	assert !report.contains('configured_memory_nodes') && !report.contains('8091')
}
