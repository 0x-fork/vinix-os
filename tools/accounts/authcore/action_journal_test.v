// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module authcore

import os

fn test_apply_journal_distinguishes_the_shipped_actions_and_outcomes() ! {
	directory := os.join_path(os.dir(@FILE), '..', 'actions')
	for name, expected in {
		'network-dns-static':   ActionOutcome{'dns-profile', .dns_static_applied, .dns_static_apply_failed}
		'network-dns-dhcp':     ActionOutcome{'dns-profile', .dns_dhcp_applied, .dns_dhcp_apply_failed}
		'network-hosts-set':    ActionOutcome{'hosts-mapping', .hosts_set_applied, .hosts_set_apply_failed}
		'network-hosts-remove': ActionOutcome{'hosts-mapping', .hosts_remove_applied, .hosts_remove_apply_failed}
		'network-ipv4-gateway': ActionOutcome{'ipv4-apply', .ipv4_gateway_applied, .ipv4_gateway_apply_failed}
		'network-ipv4-profile': ActionOutcome{'ipv4-apply', .ipv4_profile_applied, .ipv4_profile_apply_failed}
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
		if action.args[0] == 'ipv4' {
			assert action_outcome(Action{ ...action, input: true }) == none
		}
	}
	for name in ['network-ipv4-profile-trial', 'network-ipv4-profile-confirm',
		'network-ipv4-profile-cancel', 'network-ipv4-profile-trial-status',
		'network-ipv4-profile-trial-status-json'] {
		action := parse_action(name, os.read_file(os.join_path(directory, name))!)!
		assert action_outcome(action) == none
	}
}

fn test_storage_apply_journal_requires_the_shipped_action_identity() ! {
	directory := os.join_path(os.dir(@FILE), '..', 'actions')
	for name, expected in {
		'storage-map-apply':    ActionOutcome{'storage-mapping', .storage_map_applied, .storage_map_apply_failed}
		'storage-grow-apply':   ActionOutcome{'storage-mapping', .storage_grow_applied, .storage_grow_apply_failed}
		'storage-remove-apply': ActionOutcome{'storage-mapping', .storage_remove_applied, .storage_remove_apply_failed}
	} {
		action := parse_action(name, os.read_file(os.join_path(directory, name))!)!
		outcome := action_outcome(action)?
		assert outcome == expected
		assert outcome.kind(RunResult{started: true}) == expected.applied
		assert outcome.kind(RunResult{started: true, status: 1}) == expected.failed
		assert outcome.kind(RunResult{}) == expected.failed
		assert action_outcome(Action{ ...action, auth: .self }) == none
		assert action_outcome(Action{ ...action, name: 'storage-list' }) == none
		assert action_outcome(Action{ ...action, exec: '/usr/bin/vinix-volume' }) == none
		assert action_outcome(Action{ ...action, input: true }) == none
		assert action_outcome(Action{ ...action, args: ['status'] }) == none
		assert action_outcome(Action{ ...action, args: [] }) == none
		assert action_outcome(Action{ ...action, args: [...action.args, 'extra'] }) == none
	}
}
