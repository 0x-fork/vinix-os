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
	for name in ['account-list', 'account-list-json'] {
		path := os.join_path(root, 'tools/accounts/actions', name)
		content := os.read_file(path) or {
			eprintln(err)
			exit(2)
		}
		files << hwhost.RootFile{ path: 'usr/share/vinix/actions/${name}', text: content }
	}
	suite := hwhost.Suite{
		name:         'account-inventory'
		guest:        'tests/accounts/guest'
		guest_flags:  ['-enable-globals']
		module_paths: ['.', 'tools/accounts', 'tools/security-events', 'tools/keyring']
		programs:     [
			hwhost.Program{ source: 'tools/accounts/account.v', path: 'usr/sbin/vinix-account' },
			hwhost.Program{ source: 'tools/accounts/authd.v', path: 'usr/sbin/vinix-authd' },
			hwhost.Program{ source: 'tools/accounts/admin.v', path: 'usr/bin/vinix-admin' },
			hwhost.Program{ source: 'tools/accounts/auth.v', path: 'usr/bin/vinix-auth' },
		]
		files:        files
		directories:  ['run', 'home', 'var/log', 'usr/share/vinix/actions', 'tmp:1777']
		scenarios:    [
			hwhost.Scenario{
				name:     'account-inventory'
				arches:   ['aarch64', 'x86_64']
				required: ['HWTEST START account-inventory',
					'HWTEST INFO authorized account JSON inventory, complete UID pagination and text compatibility',
					'HWTEST PASS account-inventory']
				ending:   .poweroff
			},
		]
	}
	exit(hwhost.run_suite(suite, os.args[1..], @FILE))
}
