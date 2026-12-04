// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import hwhost
import os

fn main() {
	root := hwhost.find_root(@FILE) or {
		eprintln(err)
		exit(2)
	}
	mut files := [
		hwhost.RootFile{ path: 'etc/passwd', text: 'root:x:0:0:root:/root:/bin/sh\n' },
		hwhost.RootFile{ path: 'etc/group', text: 'root:x:0:\ntty:x:5:\n' },
		hwhost.RootFile{ path: 'etc/vinix/auth.conf', text: 'scrypt_ln = 10\n' },
	]
	for operation in ['start', 'stop', 'restart', 'enable', 'disable'] {
		name := 'session-service-${operation}'
		path := os.join_path(root, 'tools/accounts/actions', name)
		content := os.read_file(path) or {
			eprintln(err)
			exit(2)
		}
		files << hwhost.RootFile{ path: 'usr/share/vinix/actions/${name}', text: content }
	}
	suite := hwhost.Suite{
		name:         'service-admin'
		guest:        'tests/accounts/guest'
		guest_flags:  ['-enable-globals']
		module_paths: ['.', 'tools/accounts', 'tools/security-events', 'tools/keyring']
		programs:     [
			hwhost.Program{ source: 'tools/accounts/account.v', path: 'usr/sbin/vinix-account' },
			hwhost.Program{ source: 'tools/accounts/authd.v', path: 'usr/sbin/vinix-authd' },
			hwhost.Program{ source: 'tools/accounts/admin.v', path: 'usr/bin/vinix-admin' },
			hwhost.Program{ source: 'tools/accounts/auth.v', path: 'usr/bin/vinix-auth' },
			hwhost.Program{
				source: 'desktop/services/session'
				path:   'usr/bin/vinix-session'
				flags:  ['-enable-globals', '-manualfree']
			},
			hwhost.Program{
				source: 'desktop/services/runner'
				path:   'usr/bin/vinix-service-runner'
				flags:  ['-enable-globals', '-manualfree']
			},
			hwhost.Program{
				source: 'tests/accounts/service-admin-guest.v'
				path:   'usr/bin/service-admin-fixture'
				flags:  ['-enable-globals']
			},
		]
		files:        files
		directories:  ['run', 'home', 'var/log', 'usr/share/vinix/actions', 'tmp:1777']
		scenarios:    [
			hwhost.Scenario{
				name:     'service-admin'
				arches:   ['aarch64', 'x86_64']
				required: ['HWTEST START service-admin',
					'HWTEST INFO Service log JSON checked the private tail, byte limit and caller isolation',
					'HWTEST INFO Service log counts checked the private tail, clipping and caller isolation',
					'HWTEST INFO Service restart status checked wait status, retry budget, live backoff and caller isolation',
					'HWTEST INFO Service dependencies checked a transitive provider stop, recovery and caller isolation',
					'HWTEST INFO Authenticated service restart replaced the provider and its consumers without changing saved configuration',
					'HWTEST PASS service-admin']
				ending:   .poweroff
			},
		]
	}
	exit(hwhost.run_suite(suite, os.args[1..], @FILE))
}
