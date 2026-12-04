// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import hwhost
import os

fn main() {
	suite := hwhost.Suite{
		name:         'activity-process-disk-io'
		guest:        'tests/activity-monitor/process-disk-io/guest'
		module_paths: ['.']
		scenarios:    [
			hwhost.Scenario{
				name:         'process-disk-io'
				about:        'process-owned disk transfers and procfs inspection boundaries'
				arches:       ['aarch64', 'x86_64']
				qemu_aarch64: ['-drive', 'if=none,id=activity-disk,format=raw,file={state}/activity.raw',
					'-device', 'virtio-blk-device,drive=activity-disk']
				qemu_x86_64:  ['-drive', 'if=ide,format=raw,file={state}/activity.raw']
				disks:        [hwhost.Disk{name: 'activity.raw', size_mib: 24, header: 'VINIX-ACTIVITY-DISK'}]
				disk_bytes:   [hwhost.DiskBytes{
					disk:   'activity.raw'
					offset: 16 * 1024 * 1024
					text:   'VINIX-ACTIVITY-WRITE'
				}]
				required:     ['HWTEST START process-disk-io',
					'HWTEST INFO ordinary worker read 4096 bytes and wrote 4096 bytes',
					'HWTEST INFO idle counters stayed unchanged and foreign process remained private',
					'HWTEST PASS process-disk-io']
				ending:       .poweroff
				timeout:      110
			},
		]
	}
	exit(hwhost.run_suite(suite, os.args[1..], @FILE))
}
