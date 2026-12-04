// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import hwhost
import os

const apply_network = 'user,net=10.0.2.0/24,host=10.0.2.18,dns=10.0.2.3,restrict=on,tftp={state}/tftp'

fn qualify_ipv4_apply() !int {
	if os.args.len != 6 {
		return error('usage: run-ipv4-apply ARCH KERNEL AUTH_ROOT SYSTEM_ROOT STATE')
	}
	arch := os.args[1]
	kernel := os.args[2]
	auth_root := os.args[3]
	system_root := os.args[4]
	state := os.args[5]
	root := hwhost.find_root(@FILE)!
	host := hwhost.find_host(root, arch, '')!
	modules := ['.', 'tools/accounts', 'tools/security-events', 'tools/keyring']
	guest := hwhost.build_program_with_flags(host, os.join_path(root, 'tests/accounts/guest'),
		os.join_path(state, 'guest'), 'init', modules, ['-enable-globals'])!
	mut files := [
		hwhost.RootFile{ path: 'etc/passwd', text: 'root:x:0:0:root:/root:/bin/sh\n' },
		hwhost.RootFile{ path: 'etc/group', text: 'root:x:0:\ntty:x:5:\n' },
		hwhost.RootFile{ path: 'etc/vinix/auth.conf', text: '# for the tests only\nscrypt_ln = 10\n' },
	]
	actions := os.join_path(root, 'tools/accounts/actions')
	for name in os.ls(actions)! {
		files << hwhost.RootFile{
			path: os.join_path('usr/share/vinix/actions', name)
			text: os.read_file(os.join_path(actions, name))!
		}
	}
	mut binaries := ['usr/bin/vinix-auth', 'usr/sbin/vinix-account'].map(hwhost.RootBinary{
		source: os.join_path(auth_root, it)
		path:   it
	})
	binaries << ['usr/bin/vinix-admin', 'usr/sbin/vinix-system'].map(hwhost.RootBinary{
		source: os.join_path(system_root, it)
		path:   it
	})
	extras := hwhost.build_extras(host, hwhost.Suite{
		module_paths: modules
		programs:     [hwhost.Program{ source: 'tools/accounts/authd.v', path: 'usr/sbin/vinix-authd' }]
		binaries:     binaries
		files:        files
		directories:  ['run', 'home', 'var/log', 'usr/share/vinix/actions', 'tmp:1777']
	}, os.join_path(state, 'guest'))!
	checks := {
		'managed-gateway':      'IPv4 gateway applies recorded private success and failure outcomes and count-only export'
		'managed-ipv4-profile': 'IPv4 profile applies recorded private success and failure outcomes and count-only export'
		'managed-ipv4-trial':   'IPv4 trial actions and direct root applies emitted no immediate apply outcome'
	}
	mut failed := false
	for name, marker in checks {
		scenario := hwhost.Scenario{
			name:         name
			arches:       ['aarch64', 'x86_64']
			cmdline:      'vinix.ipv4=10.0.2.6/28,10.0.2.3'
			qemu_aarch64: ['-netdev', apply_network + ',id=gatewaynet', '-device',
				'virtio-net-device,netdev=gatewaynet']
			qemu_x86_64:  ['-nic', apply_network + ',model=e1000']
			files:        [hwhost.StateFile{ path: 'tftp/gateway-probe', text: 'vinix-live-gateway' }]
			required:     ['HWTEST START ${name}', 'HWTEST INFO ${marker}', 'HWTEST PASS ${name}']
			ending:       .poweroff
		}
		outcome := hwhost.run_scenario(host, scenario, hwhost.Run{
			kernel:  kernel
			guest:   guest
			extras:  extras
			state:   os.join_path(state, name)
			timeout: 420
			keep:    true
		})
		println(hwhost.report(arch, outcome))
		failed = failed || !outcome.passed
	}
	return if failed { 1 } else { 0 }
}

fn main() {
	hwhost.watch_interrupts()
	exit(qualify_ipv4_apply() or {
		eprintln(err)
		2
	})
}
