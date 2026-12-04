// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import hwhost
import os

fn check() ! {
	if os.args.len != 4 {
		return error('usage: run.v AARCH64-KERNEL VINIX-SCREENSHOT NEW-STATE-DIR')
	}
	root := hwhost.find_root(@FILE)!
	host := hwhost.find_host(root, 'aarch64', '')!
	state := os.abs_path(os.args[3])
	os.mkdir(state)!
	extras := state + '/extra'
	os.mkdir_all(extras + '/bin')!
	tool := extras + '/bin/vinix-screenshot'
	os.cp(os.args[2], tool)!
	os.chmod(tool, 0o755)!
	guest := hwhost.build_program_with_flags(host, os.join_path(os.dir(@FILE), 'guest'),
		state + '/guest', 'init', ['.', 'build-support'], ['-d', 'glibc'])!
	result := hwhost.run_scenario(host, hwhost.Scenario{
		name:      'screenshot-cli'
		required:  ['SCREENSHOT CLI PASS']
		forbidden: ['SCREENSHOT CLI FAIL', 'V panic']
		ending:    .running
	}, hwhost.Run{
		kernel:  os.real_path(os.args[1])
		guest:   guest
		extras:  extras
		state:   state + '/boot'
		timeout: 45
	})
	if !result.passed { return error('${result.reason}\n${result.tail.join('\n')}') }
	println('SCREENSHOT CLI PASS')
}

fn main() {
	check() or {
		eprintln(err)
		exit(1)
	}
}
