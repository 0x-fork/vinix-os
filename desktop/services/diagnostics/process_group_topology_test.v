// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.activitygroupio
import io.util
import json2
import os

fn test_group_topology_encodes_verified_zero_and_false() ! {
	root := util.temp_dir(path: os.real_path(os.temp_dir()), pattern: 'vinix-group-topology-*')!
	defer { os.rmdir_all(root) or {} }
	os.write_file(root + '/cgroup.stat', 'nr_descendants 0\nnr_dying_descendants 0\n')!
	os.write_file(root + '/cgroup.max.descendants', '0\n')!
	os.write_file(root + '/cgroup.max.depth', 'max\n')!
	os.write_file(root + '/cgroup.events', 'populated 0\nfrozen 1\n')!
	os.write_file(root + '/cgroup.freeze', '0\n')!
	directory := activitygroupio.open_directory(root)
	assert directory >= 0
	defer { C.close(directory) }
	binding := ProcessGroupBinding{ device: u64(os.stat(root)!.dev), path: '/batch' }
	report := process_group_topology_at(42, directory, binding)
	defer { unsafe { report.cgroup.free() } }
	encoded := json2.encode(report)
	defer { unsafe { encoded.free() } }
	assert encoded == '{"version":1,"pid":42,"cgroup":"/batch","descendants":0,"max_descendants":{"value":0,"unlimited":false},"max_depth":{"unlimited":true},"populated":false,"freeze_requested":false,"frozen":true}'

	os.write_file(root + '/cgroup.max.descendants', 'invalid\n')!
	os.write_file(root + '/cgroup.events', 'populated 1\n')!
	os.rm(root + '/cgroup.freeze')!
	partial := process_group_topology_at(42, directory, binding)
	defer { unsafe { partial.cgroup.free() } }
	assert partial == ProcessGroupTopology{
		...report
		max_descendants:  none
		populated:        true
		freeze_requested: none
		frozen:           none
	}
	encoded_partial := json2.encode(partial)
	defer { unsafe { encoded_partial.free() } }
	assert encoded_partial == '{"version":1,"pid":42,"cgroup":"/batch","descendants":0,"max_depth":{"unlimited":true},"populated":true}'
}
