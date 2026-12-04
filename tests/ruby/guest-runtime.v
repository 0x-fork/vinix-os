// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import hwhost
import os

fn qualify(kernel string, ruby string, base string, state string) ! {
	root := hwhost.find_root(@FILE)!
	host := hwhost.find_host(root, 'aarch64', '')!
	os.mkdir(state)!
	stage := state + '/stage'
	os.mkdir(stage)!
	hwhost.run_tool(['cp', '-Rp', ruby + '/.', stage], {}, state + '/stage.log', 60)!
	for member in ['bin/busybox', 'lib/ld-musl-aarch64.so.1'] {
		path := stage + '/' + member
		os.mkdir_all(os.dir(path))!
		os.cp(base + '/' + member, path)!
		os.chmod(path, 0o755)!
	}
	os.symlink('busybox', stage + '/bin/sh')!
	os.symlink('ld-musl-aarch64.so.1', stage + '/lib/libc.musl-aarch64.so.1')!
	guest := hwhost.build_program(host, root + '/tests/ruby/vinix-guest', state + '/guest', 'init', [])!
	outcome := hwhost.run_scenario(host, hwhost.Scenario{
		name:     'ruby-runtime'
		arches:   ['aarch64']
		required: ['HWTEST START ruby-runtime', 'RUBY SMOKE PASS (0 failures)', 'HWTEST PASS ruby-runtime']
		ending:   .poweroff
		timeout:  120
	}, hwhost.Run{
		kernel:  kernel
		guest:   guest
		extras:  stage
		state:   state + '/boot'
		timeout: 120
		keep:    true
	})
	println(hwhost.report(host.arch, outcome))
	if !outcome.passed { return error('Ruby guest failed: ${outcome.reason}') }
}

fn main() {
	if os.args.len != 5 {
		eprintln('Usage: ruby-guest-runtime KERNEL RUBY_STAGE BASE_USERLAND NEW_STATE')
		exit(2)
	}
	qualify(os.abs_path(os.args[1]), os.abs_path(os.args[2]), os.abs_path(os.args[3]),
		os.abs_path(os.args[4])) or {
		eprintln(err)
		exit(1)
	}
}
