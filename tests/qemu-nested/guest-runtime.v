// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import hwhost
import os

fn qualify(kernel string, stage string, state string) ! {
	root := hwhost.find_root(@FILE)!
	host := hwhost.find_host(root, 'aarch64', '')!
	os.mkdir(state)!
	guest := hwhost.build_program(host, root + '/tests/qemu-nested/vinix-guest', state + '/guest', 'init', [])!
	outcome := hwhost.run_scenario(host, hwhost.Scenario{
		name:     'qemu-native-runtime'
		arches:   ['aarch64']
		required: ['HWTEST START qemu-native-runtime', 'QEMU emulator version ', 'qemu-img version ',
			'No errors were found on the image.', 'HWTEST PASS qemu-native-runtime']
		ending:   .poweroff
		timeout:  90
	}, hwhost.Run{
		kernel:     kernel
		guest:      guest
		extras:     stage
		state:      state + '/boot'
		timeout:    90
		memory_mib: 2048
		keep:       true
	})
	println(hwhost.report(host.arch, outcome))
	if !outcome.passed { return error('QEMU runtime guest failed: ${outcome.reason}') }
}

fn main() {
	if os.args.len != 4 {
		eprintln('Usage: qemu-guest-runtime KERNEL QEMU_STAGE NEW_STATE')
		exit(2)
	}
	qualify(os.abs_path(os.args[1]), os.abs_path(os.args[2]), os.abs_path(os.args[3])) or {
		eprintln(err)
		exit(1)
	}
}
