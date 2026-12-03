// SPDX-License-Identifier: GPL-2.0-or-later
module main

import hwhost
import os

fn main() {
	suite := hwhost.Suite{
		name:         'activity-open-file-limits'
		guest:        'tests/activity-monitor/open-file-limits/guest'
		module_paths: ['.']
		scenarios:    [hwhost.Scenario{
			name:     'open-file-limits'
			about:    'parse the live process limits exposed to Activity Monitor'
			arches:   ['aarch64', 'x86_64']
			required: ['HWTEST START open-file-limits',
				'HWTEST CASE root and UID 1000 matched finite RLIMIT_NOFILE values to proc and accounting identity',
				'HWTEST CASE parent observed a stable zero soft and hard limit on its live child',
				'HWTEST PASS open-file-limits']
			ending:   .poweroff
			timeout:  160
		}]
	}
	exit(hwhost.run_suite(suite, os.args[1..], @FILE))
}
