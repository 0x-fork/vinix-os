// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import hwhost
import os

fn qualify(kernel string, minirootfs string, x11 string, wine string, state string) ! {
	root := hwhost.find_root(@FILE)!
	host := hwhost.find_host(root, 'aarch64', '')!
	os.mkdir(state)!
	extras := state + '/extras'
	os.mkdir(extras)!
	defer { os.rmdir_all(extras) or {} }
	log := state + '/materialize.log'
	hwhost.run_tool(['tar', '-xzf', minirootfs, '-C', extras], {}, log, 300)!
	for stage in [x11, wine] {
		hwhost.run_tool(['rsync', '-aH', stage + '/', extras + '/'], {}, log, 300)!
	}
	// The harness installs the fixture as PID 1. Alpine's init normally
	// resolves to BusyBox, which the Wine smoke scripts still need intact.
	os.rm(extras + '/sbin/init')!
	flags := if os.getenv('VINIX_WINE_SMOKE_TRACE32') == '1' { ['-d', 'wine_smoke_trace32'] } else { []string{} }
	guest := hwhost.build_program_with_flags(host, os.dir(@FILE) + '/signed-runtime-guest', state + '/guest',
		'init', ['.', 'tools/packages'], flags)!
	outcome := hwhost.run_scenario(host, hwhost.Scenario{
		name:      'signed-wine-runtime'
		arches:    ['aarch64']
		qemu:      ['-nic', 'none']
		required:  ['HWTEST START signed-wine-runtime', 'HWTEST WINE X11 READY',
			'Wine Win64 smoke test passed.', 'Wine32 PE32 smoke test passed.',
			'HWTEST PASS signed-wine-runtime']
		ending:    .poweroff
	}, hwhost.Run{
		kernel:     kernel
		guest:      guest
		extras:     extras
		state:      state + '/boot'
		timeout:    300
		memory_mib: 4096
		keep:       true
	})
	println(hwhost.report(host.arch, outcome))
	if !outcome.passed {
		return error('Wine smoke guest failed: ${outcome.reason}')
	}
}

fn main() {
	hwhost.watch_interrupts()
	if os.args.len != 6 {
		eprintln('Usage: signed-wine-runtime KERNEL MINIROOTFS X11_STAGE WINE_STAGE NEW_STATE')
		exit(2)
	}
	qualify(os.abs_path(os.args[1]), os.abs_path(os.args[2]), os.abs_path(os.args[3]),
		os.abs_path(os.args[4]), os.abs_path(os.args[5])) or {
		eprintln(err)
		exit(if hwhost.interrupted() { 130 } else { 1 })
	}
}
