// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module networkinterfaces

import json2

fn test_network_summary_counts_only_flags_addresses_and_default_routes() {
	snapshot := NetworkSnapshot{
		interfaces: [
			SnapshotInterface{
				link: Interface{
					index:            7
					name:             'private-link'
					admin_up:         true
					hardware_address: '52:54:00:18:14:26'
					addresses:        [Address{family: 'ipv4', address: '192.0.2.2', prefix: 24},
						Address{family: 'ipv4', address: '192.0.2.3', prefix: 24},
						Address{family: 'ipv6', address: 'fe80::1', prefix: 64}]
				}
				routes: [Route{family: 'ipv4', destination: '0.0.0.0', gateway: '192.0.2.1'},
					Route{family: 'ipv6', destination: '::', gateway: 'fe80::2'},
					Route{family: 'ipv4', destination: '192.0.2.0', prefix: 24},
					Route{family: 'ipv6', destination: 'fe80::', prefix: 64}]
				receive: ReceiveCounters{bytes: 813}
			},
			SnapshotInterface{link: Interface{index: 9, name: 'idle-link', lower_up: true}},
		]
	}
	assert json2.encode(snapshot.summary()) == '{"version":1,"interfaces":2,"admin_up":1,"lower_up":1,"ipv4_addresses":2,"ipv6_addresses":1,"ipv4_default_routes":1,"ipv6_default_routes":1}'
	assert NetworkSnapshot{}.summary() == NetworkSummary{}
}
