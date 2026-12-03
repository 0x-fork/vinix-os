// SPDX-License-Identifier: GPL-2.0-or-later
module authcore

import desktop.diagnosticlog

fn dns_action_kind(action Action, result RunResult) ?diagnosticlog.Kind {
	if action.auth != .admin || action.exec != '/usr/sbin/vinix-system' || action.args.len != 2
		|| action.args[0] != 'dns' {
		return none
	}
	succeeded := result.started && result.status == 0
	if action.name == 'network-dns-static' && action.args[1] == 'apply-static' {
		return if succeeded {
			diagnosticlog.Kind.dns_static_applied
		} else {
			.dns_static_apply_failed
		}
	}
	if action.name == 'network-dns-dhcp' && action.args[1] == 'apply-dhcp' {
		return if succeeded { diagnosticlog.Kind.dns_dhcp_applied } else { .dns_dhcp_apply_failed }
	}
	return none
}

// Record an attempted, authorized apply without copying request data or the action's output.
fn (env Env) report_action_result(action Action, result RunResult) {
	if !env.journal_actions { return }
	if kind := dns_action_kind(action, result) {
		diagnosticlog.report_system(diagnosticlog.event(kind, 'dns-profile', 0, 0))
	}
}
