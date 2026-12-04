// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import hwhost
import os

const mac = '52:54:00:18:14:26'

fn scenario(name string, cmdline string, attached bool) hwhost.Scenario {
	return hwhost.Scenario{
		name:         name
		about:        'read ${name} network inventories and both snapshot views as UID 1000'
		arches:       ['aarch64', 'x86_64']
		cmdline:      cmdline
		qemu_aarch64: if attached {
			['-netdev', 'user,id=inventory,restrict=on,tftp={state}/tftp', '-device',
				'virtio-net-device,netdev=inventory,mac=${mac}']
		} else {
			['-nic', 'none']
		}
		qemu_x86_64:  if attached {
			['-nic', 'user,restrict=on,model=e1000,mac=${mac},tftp={state}/tftp']
		} else {
			['-nic', 'none']
		}
		files: if name == 'configured' {
			[hwhost.StateFile{path: 'tftp/counter-probe', text: 'vinix-counter-probe'}]
		} else {
			[]
		}
		required:     ['HWTEST START ${name}', 'HWTEST NETWORK uid=1000', 'HWTEST ROUTES uid=1000', 'HWTEST TRAFFIC uid=1000',
			'HWTEST SNAPSHOT uid=1000', 'HWTEST INTERFACE SNAPSHOT uid=1000', 'HWTEST NETWORK SUMMARY uid=1000',
			'HWTEST TRAFFIC DELTA uid=1000', 'HWTEST INTERFACE TRAFFIC DELTA uid=1000', 'HWTEST TCP LISTENERS uid=1000',
			'HWTEST TCP LISTENER INVENTORY uid=1000', 'HWTEST PASS ${name}']
		ending:       .poweroff
		timeout:      60
	}
}

fn main() {
	const_profile := 'vinix.ipv4=10.0.2.6/28,10.0.2.3'
	suite := hwhost.Suite{
		name:         'network-interface-inventory'
		guest:        'tests/network-interface-inventory/guest.v'
		module_paths: ['.', 'tools/accounts']
		programs:     [
			hwhost.Program{ source: 'tools/accounts/admin.v', path: 'usr/bin/vinix-admin' },
			hwhost.Program{ source: 'tools/accounts/system.v', path: 'usr/sbin/vinix-system' },
		]
		scenarios:    [
			scenario('loopback', '', false),
			scenario('unconfigured', const_profile + ' vinix.ipv4=dhcp', true),
			scenario('configured', const_profile, true),
		]
	}
	exit(hwhost.run_suite(suite, os.args[1..], @FILE))
}
