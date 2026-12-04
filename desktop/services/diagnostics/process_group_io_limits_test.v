// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.activitygroupio
import io.util
import json2
import os

fn encoded_group_io_limits(directory int, device u64) string {
	report := ProcessGroupIoLimits{
		pid:     42
		cgroup:  '/batch'.clone()
		devices: read_group_io_devices(directory, device)
	}
	defer { report.release() }
	return json2.encode(report)
}

fn test_group_io_limits_distinguish_empty_and_unavailable_controls() ! {
	root := util.temp_dir(path: os.real_path(os.temp_dir()), pattern: 'vinix-group-io-limits-*')!
	defer { os.rmdir_all(root) or {} }
	directory := activitygroupio.open_directory(root)
	assert directory >= 0
	defer { C.close(directory) }
	device := u64(os.stat(root)!.dev)
	path := root + '/io.max'
	missing := encoded_group_io_limits(directory, device)
	defer { unsafe { missing.free() } }
	assert missing == '{"version":1,"pid":42,"cgroup":"/batch"}'
	os.write_file(path, '1:1 rbps=max wbps=max riops=max wiops=max\n')!
	empty := encoded_group_io_limits(directory, device)
	defer { unsafe { empty.free() } }
	assert empty == '{"version":1,"pid":42,"cgroup":"/batch","devices":[]}'
	os.write_file(path, '8:17 rbps=max wbps=18446744073709551615 riops=max wiops=12\n8:2 rbps=10 wbps=max riops=22 wiops=max\n')!
	configured := encoded_group_io_limits(directory, device)
	defer { unsafe { configured.free() } }
	assert configured == '{"version":1,"pid":42,"cgroup":"/batch","devices":[{"major":8,"minor":2,"read_bytes_per_second":10,"read_ops_per_second":22},{"major":8,"minor":17,"write_bytes_per_second":18446744073709551615,"write_ops_per_second":12}]}'
	os.write_file(path, '8:2 rbps=0 wbps=max riops=max wiops=12\n')!
	invalid := encoded_group_io_limits(directory, device)
	defer { unsafe { invalid.free() } }
	assert invalid == missing
}
