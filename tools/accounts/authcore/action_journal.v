// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module authcore

import desktop.diagnosticlog

struct ActionOutcome {
	component string
	applied   diagnosticlog.Kind
	failed    diagnosticlog.Kind
}

fn action_outcome(action Action) ?ActionOutcome {
	if action.auth != .admin {
		return none
	}
	if action.exec == '/usr/sbin/vinix-volume' && !action.input && action.args.len == 1 {
		if action.name == 'storage-map-apply' && action.args[0] == 'apply-map' {
			return ActionOutcome{'storage-mapping', .storage_map_applied, .storage_map_apply_failed}
		}
		if action.name == 'storage-grow-apply' && action.args[0] == 'apply-grow' {
			return ActionOutcome{'storage-mapping', .storage_grow_applied, .storage_grow_apply_failed}
		}
		if action.name == 'storage-remove-apply' && action.args[0] == 'apply-remove' {
			return ActionOutcome{'storage-mapping', .storage_remove_applied, .storage_remove_apply_failed}
		}
	}
	if action.exec != '/usr/sbin/vinix-system' || action.args.len != 2 {
		return none
	}
	if action.args[0] == 'dns' {
		if action.name == 'network-dns-static' && action.args[1] == 'apply-static' {
			return ActionOutcome{'dns-profile', .dns_static_applied, .dns_static_apply_failed}
		}
		if action.name == 'network-dns-dhcp' && action.args[1] == 'apply-dhcp' {
			return ActionOutcome{'dns-profile', .dns_dhcp_applied, .dns_dhcp_apply_failed}
		}
	}
	if action.args[0] == 'hosts' {
		if action.name == 'network-hosts-set' && action.args[1] == 'apply-set' {
			return ActionOutcome{'hosts-mapping', .hosts_set_applied, .hosts_set_apply_failed}
		}
		if action.name == 'network-hosts-remove' && action.args[1] == 'apply-remove' {
			return ActionOutcome{'hosts-mapping', .hosts_remove_applied, .hosts_remove_apply_failed}
		}
	}
	if action.args[0] == 'ipv4' && !action.input {
		if action.name == 'network-ipv4-gateway' && action.args[1] == 'gateway-apply' {
			return ActionOutcome{'ipv4-apply', .ipv4_gateway_applied, .ipv4_gateway_apply_failed}
		}
		if action.name == 'network-ipv4-profile' && action.args[1] == 'profile-apply' {
			return ActionOutcome{'ipv4-apply', .ipv4_profile_applied, .ipv4_profile_apply_failed}
		}
	}
	return none
}

fn (outcome ActionOutcome) kind(result RunResult) diagnosticlog.Kind {
	return if result.started && result.status == 0 { outcome.applied } else { outcome.failed }
}

// Record an attempted, authorized apply without copying request data or the action's output.
fn (env Env) report_action_result(action Action, result RunResult) {
	if !env.journal_actions { return }
	if outcome := action_outcome(action) {
		diagnosticlog.report_system(diagnosticlog.event(outcome.kind(result), outcome.component, 0, 0))
	}
}
