// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import hwhost
import os

fn qualify(kernel string, java string, busybox string, state string) ! {
	root := hwhost.find_root(@FILE)!
	host := hwhost.find_host(root, 'aarch64', '')!
	os.mkdir(state)!
	stage := state + '/stage'
	os.mkdir(stage)!
	hwhost.run_tool(['cp', '-Rp', java + '/.', stage], {}, state + '/stage.log', 60)!
	os.mkdir_all(stage + '/bin')!
	os.cp(busybox, stage + '/bin/busybox')!
	os.chmod(stage + '/bin/busybox', 0o755)!
	for command in ['sh', 'mkdir', 'rm'] {
		os.symlink('busybox', stage + '/bin/' + command)!
	}
	guest := hwhost.build_program(host, root + '/tests/java/vinix-guest', state + '/guest', 'init', [])!
	outcome := hwhost.run_scenario(host, hwhost.Scenario{
		name:     'java-runtime'
		arches:   ['aarch64']
		required: ['HWTEST START java-runtime', 'VINIX ARM64 OPENJDK JRE/JDK BOOT TEST: PASS', 'HWTEST PASS java-runtime']
		ending:   .poweroff
		timeout:  120
	}, hwhost.Run{
		kernel:     kernel
		guest:      guest
		extras:     stage
		state:      state + '/boot'
		timeout:    120
		memory_mib: 2048
		keep:       true
	})
	println(hwhost.report(host.arch, outcome))
	if !outcome.passed { return error('Java guest failed: ${outcome.reason}') }
}

fn main() {
	if os.args.len != 5 {
		eprintln('Usage: java-guest-runtime KERNEL JAVA_STAGE BUSYBOX NEW_STATE')
		exit(2)
	}
	qualify(os.abs_path(os.args[1]), os.abs_path(os.args[2]), os.abs_path(os.args[3]),
		os.abs_path(os.args[4])) or {
		eprintln(err)
		exit(1)
	}
}
