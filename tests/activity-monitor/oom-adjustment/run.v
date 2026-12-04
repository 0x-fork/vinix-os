// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import hwhost
import os

fn main() {
	suite := hwhost.Suite{
		name:      'activity-oom-adjustment'
		guest:     'tests/activity-monitor/oom-adjustment/guest'
		scenarios: [hwhost.Scenario{
			name:     'oom-adjustment'
			about:    'per-process OOM adjustment and accounting identity'
			arches:   ['aarch64', 'x86_64']
			required: ['HWTEST START oom-adjustment',
				'HWTEST CASE live OOM adjustment preserved signed bounds and accounting identity',
				'HWTEST CASE UID 1000 read its inherited OOM adjustment and own accounting identity',
				'HWTEST PASS oom-adjustment']
			ending:   .poweroff
			timeout:  160
		}]
	}
	exit(hwhost.run_suite(suite, os.args[1..], @FILE))
}
