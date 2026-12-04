// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import hwhost
import os

fn main() {
	suite := hwhost.Suite{
		name:         'storage-mount-inventory'
		guest:        'tests/storage-mount-inventory/guest.v'
		module_paths: ['.', 'tools/accounts']
		programs:     [
			hwhost.Program{ source: 'tools/accounts/admin.v', path: 'usr/bin/vinix-admin' },
			hwhost.Program{ source: 'tools/accounts/system.v', path: 'usr/sbin/vinix-system' },
		]
		directories:  ['tmp:1777']
		scenarios:    [hwhost.Scenario{
			name:     'mounts-json'
			about:    'ordinary mount inventory and capacity reads inside a copied namespace'
			arches:   ['aarch64', 'x86_64']
			required: ['HWTEST START mounts-json',
				'HWTEST CAPACITY PASS caller namespace, read-only bind, and restricted path',
				'HWTEST MOUNT CAPACITY PASS descriptor identity, covered and restricted mounts',
				'HWTEST CAPACITY INTERVAL PASS monitored allocation, caller scope, and replaced mount refusal',
				'HWTEST PASS mounts-json uid=1000 private namespace and read-only bind']
			ending:   .poweroff
			timeout:  150
		}]
	}
	exit(hwhost.run_suite(suite, os.args[1..], @FILE))
}
