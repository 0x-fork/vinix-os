// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import hwhost
import os

fn main() {
	suite := hwhost.Suite{
		name:      'witty-terminal'
		guest:     'tests/witty-terminal/pty_output.c.v'
		scenarios: [
			hwhost.Scenario{
				name:     'pty-output'
				about:    'poll-driven terminal output under PTY backpressure'
				arches:   ['aarch64', 'x86_64']
				required: ['HWTEST START pty-output', 'PTY output blocking: PASS',
					'PTY output nonblocking: PASS']
				ending:   .poweroff
			},
		]
	}
	exit(hwhost.run_suite(suite, os.args[1..], @FILE))
}
