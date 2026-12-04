// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import hwhost
import os

fn main() {
	suite := hwhost.Suite{
		name:         'activity-process-network-io'
		guest:        'tests/activity-monitor/process-network-io/guest'
		module_paths: ['.']
		scenarios:    [
			hwhost.Scenario{
				name:     'process-network-io'
				about:    'per-process INET payload counters and procfs inspection boundaries'
				arches:   ['aarch64', 'x86_64']
				required: ['HWTEST START process-network-io',
					'HWTEST INFO ordinary worker received and sent 384 loopback payload bytes',
					'HWTEST INFO idle counters stayed unchanged and foreign process remained private',
					'HWTEST PASS process-network-io']
				ending:   .poweroff
				timeout:  120
			},
		]
	}
	exit(hwhost.run_suite(suite, os.args[1..], @FILE))
}
