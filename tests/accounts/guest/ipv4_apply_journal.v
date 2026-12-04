// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.diagnosticlog
import json2
import os

const ipv4_apply_component = 'ipv4-apply'
const ipv4_apply_journal_file = '/var/log/vinix-diagnostics/events.jsonl'

fn ipv4_apply_journal_denied() int {
	if _ := diagnosticlog.system() { return 1 }
	if _ := os.read_file(ipv4_apply_journal_file) { return 2 }
	return 0
}

fn require_ipv4_apply_outcomes(expected []diagnosticlog.Kind) ! {
	journal := diagnosticlog.system()!
	lines := read_text(ipv4_apply_journal_file).split_into_lines()
		.filter(it.contains('"component":"${ipv4_apply_component}"'))
	if lines.len != expected.len {
		return error('unexpected immediate IPv4 journal records: ${lines}')
	}
	boot_id := diagnosticlog.current_boot_id()!
	mut counts := map[diagnosticlog.Kind]int{}
	for i, line in lines {
		entry := json2.decode[diagnosticlog.Event](line)!
		if entry.version != 1 || entry.kind != expected[i] || entry.component != ipv4_apply_component
			|| entry.pid != 0 || entry.value != 0 || entry.boot_id != boot_id
			|| diagnosticlog.json_line(entry) != line {
			return error('invalid immediate IPv4 outcome at index ${i}: ${line}')
		}
		counts[entry.kind]++
	}
	mut rows := []diagnosticlog.Count{}
	for kind in [diagnosticlog.Kind.ipv4_gateway_applied, .ipv4_gateway_apply_failed,
		.ipv4_profile_applied, .ipv4_profile_apply_failed] {
		if count := counts[kind] { rows << diagnosticlog.Count{kind, count} }
	}
	summary := journal.summary(component: ipv4_apply_component)!
	if json2.encode(summary) != json2.encode(diagnosticlog.Summary{ events: rows }) {
		return error('unexpected immediate IPv4 count-only export: ${json2.encode(summary)}')
	}
	if expected.len > 0 && mode_of(ipv4_apply_journal_file) != 0o600 {
		return error('immediate IPv4 outcomes were stored without private journal permissions')
	}
}
