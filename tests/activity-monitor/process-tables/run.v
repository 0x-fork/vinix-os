// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import hwhost
import os

fn main() {
	suite := hwhost.Suite{
		name:  'activity-process-tables'
		guest: 'tests/activity-monitor/process_tables.v'
		scenarios: [hwhost.Scenario{
			name:     'process-tables'
			about:    'verify process snapshots and exit accounting without native GPU engine timing'
			arches:   ['aarch64', 'x86_64']
			required: ['HWTEST START process-tables', 'ACTIVITY-RSS PASS', 'ACTIVITY-EXIT PASS',
				'ACTIVITY-GPU-PROCDEV PASS']
			ending:   .running
			timeout:  120
		}]
	}
	exit(hwhost.run_suite(suite, os.args[1..], @FILE))
}
