// SPDX-License-Identifier: GPL-2.0-or-later
module authcore

import desktop.diagnosticlog
import os

fn test_managed_dns_journal_distinguishes_the_shipped_actions_and_outcomes() ! {
	directory := os.join_path(os.dir(@FILE), '..', 'actions')
	for name, expected in {
		'network-dns-static': [diagnosticlog.Kind.dns_static_applied, .dns_static_apply_failed]
		'network-dns-dhcp':   [diagnosticlog.Kind.dns_dhcp_applied, .dns_dhcp_apply_failed]
	} {
		action := parse_action(name, os.read_file(os.join_path(directory, name))!)!
		assert dns_action_kind(action, RunResult{ started: true })? == expected[0]
		assert dns_action_kind(action, RunResult{ started: true, status: 1 })? == expected[1]
		assert dns_action_kind(action, RunResult{})? == expected[1]
		assert dns_action_kind(Action{ ...action, auth: .self }, RunResult{}) == none
		assert dns_action_kind(Action{ ...action, name: 'local-action' }, RunResult{}) == none
		assert dns_action_kind(Action{ ...action, exec: '/usr/bin/other' }, RunResult{}) == none
		assert dns_action_kind(Action{ ...action, args: ['dns', 'status'] }, RunResult{}) == none
	}
}
