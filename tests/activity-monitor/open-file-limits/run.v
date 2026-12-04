// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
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
			about:    'inspect limits, security status, capabilities, filesystem credentials, scheduling, CPU time and page faults for live processes'
			arches:   ['aarch64', 'x86_64']
			required: ['HWTEST START open-file-limits',
				'HWTEST CASE root and UID 1000 matched finite RLIMIT_NOFILE values to proc and accounting identity',
				'HWTEST CASE parent observed a stable zero soft and hard limit on its live child',
				'HWTEST CASE root and UID 1000 verified memory limits and the UID 1000 locked page returned to zero',
				'HWTEST CASE stable root and UID 1000 status matched disabled, filter and strict seccomp states',
				'HWTEST CASE root and UID 1000 verified leader CPU affinity and foreign inspection denial',
				'HWTEST CASE root and UID 1000 verified live leader scheduling, nice and foreign inspection denial',
				'HWTEST CASE root and UID 1000 verified capability masks, policy changes and foreign inspection denial',
				'HWTEST DETAIL minor fault delta after sibling ran:',
				'HWTEST CASE blocked process kept both page-fault counters stable across two samples',
				'HWTEST CASE root and UID 1000 matched process page faults to stat and getrusage under protected inspection',
				'HWTEST CASE root and UID 1000 matched split process CPU time to stat and getrusage under protected inspection',
				'HWTEST CASE split CPU utilization matched getrusage during work and measured zero while blocked',
				'HWTEST DETAIL filesystem credentials uid=2402 gid=2403 umask=0027 raw_zero=00',
				'HWTEST CASE root and UID 1000 verified filesystem UIDs, GIDs and octal umasks under protected inspection',
				'HWTEST PASS open-file-limits']
			ending:   .poweroff
			timeout:  160
		}]
	}
	exit(hwhost.run_suite(suite, os.args[1..], @FILE))
}
