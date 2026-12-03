// SPDX-License-Identifier: GPL-2.0-or-later
module authcore

import os

fn test_apply_journal_distinguishes_the_shipped_actions_and_outcomes() ! {
	directory := os.join_path(os.dir(@FILE), '..', 'actions')
	for name, expected in {
		'network-dns-static':   ActionOutcome{'dns-profile', .dns_static_applied, .dns_static_apply_failed}
		'network-dns-dhcp':     ActionOutcome{'dns-profile', .dns_dhcp_applied, .dns_dhcp_apply_failed}
		'network-hosts-set':    ActionOutcome{'hosts-mapping', .hosts_set_applied, .hosts_set_apply_failed}
		'network-hosts-remove': ActionOutcome{'hosts-mapping', .hosts_remove_applied, .hosts_remove_apply_failed}
	} {
		action := parse_action(name, os.read_file(os.join_path(directory, name))!)!
		outcome := action_outcome(action)?
		assert outcome == expected
		assert outcome.kind(RunResult{started: true}) == expected.applied
		assert outcome.kind(RunResult{started: true, status: 1}) == expected.failed
		assert outcome.kind(RunResult{}) == expected.failed
		assert action_outcome(Action{ ...action, auth: .self }) == none
		assert action_outcome(Action{ ...action, name: 'local-action' }) == none
		assert action_outcome(Action{ ...action, exec: '/usr/bin/other' }) == none
		assert action_outcome(Action{ ...action, args: ['other', action.args[1]] }) == none
		assert action_outcome(Action{ ...action, args: [action.args[0], 'status'] }) == none
		assert action_outcome(Action{ ...action, args: [action.args[0]] }) == none
		assert action_outcome(Action{ ...action, args: [...action.args, 'extra'] }) == none
	}
}
