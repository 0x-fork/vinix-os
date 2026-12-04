// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.sessioncore
import desktop.sessionipc
import json2

struct ServiceStatusRow {
	name      string
	state     string
	enabled   bool
	requested bool
	pid       int
	last_outcome         ?string
	last_wait_status     ?int
	restart_budget_used  ?int
	restart_limit        ?int
	backoff_remaining_ms ?int
}

struct ServiceStatusReport {
	version  int = 1
	services []ServiceStatusRow
}

fn valid_service_state(value string) bool {
	$for state in sessioncore.ServiceState.values {
		if value == state.name { return true }
	}
	return false
}

fn parse_service_status_row(line string, detailed bool) !ServiceStatusRow {
	fields := sessioncore.fields(line)!
	expected_fields := if detailed { 10 } else { 5 }
	if fields.count != expected_fields {
		return error('invalid service status row')
	}
	name, state, enabled, requested, pid := fields.values[0], fields.values[1], fields.values[2], fields.values[3], fields.values[4]
	if !sessioncore.identifier(name) || !valid_service_state(state)
		|| enabled !in ['0', '1']! || requested !in ['0', '1']! {
		return error('invalid service status row')
	}
	row := ServiceStatusRow{
		name: name
		state: state
		enabled: enabled == '1'
		requested: requested == '1'
		pid: int(sessioncore.number(pid, 0, 2147483647)!)
	}
	if !detailed { return row }
	outcome, wait_status, used, limit, backoff := fields.values[5], fields.values[6], fields.values[7], fields.values[8], fields.values[9]
	has_wait_status := wait_status != '-'
	has_backoff := backoff != '-'
	if outcome !in ['none', 'launch_failed', 'wait_status']!
		|| (outcome == 'wait_status') != has_wait_status
		|| (state == 'backoff') != has_backoff {
		return error('invalid service status details')
	}
	restart_limit := int(sessioncore.number(limit, 0, sessioncore.max_service_restart_limit)!)
	return ServiceStatusRow{
		...row
		last_outcome: outcome
		last_wait_status: if has_wait_status { ?int(int(sessioncore.number(wait_status, 0, 65535)!)) } else { none }
		restart_budget_used: int(sessioncore.number(used, 0, restart_limit + 1)!)
		restart_limit: restart_limit
		backoff_remaining_ms: if has_backoff { ?int(int(sessioncore.number(backoff, 0, sessioncore.max_service_backoff_ms)!)) } else { none }
	}
}

@[params]
struct ServiceStatusFormat {
	detailed bool
}

fn parse_service_status(reply string, detailed bool, mut rows []ServiceStatusRow) ! {
	header := if detailed { sessioncore.service_status_detail_header } else { sessioncore.service_status_header }
	if !reply.starts_with(header) || !reply.ends_with('\n') {
		return error('invalid service status reply')
	}
	mut start := header.len
	for end in start .. reply.len {
		if reply[end] != `\n` { continue }
		if rows.len == sessioncore.max_services { return error('too many service status rows') }
		row := parse_service_status_row(unsafe { tos(&reply.str[start], end - start) }, detailed)!
		if rows.any(it.name == row.name) { return error('duplicate service status row') }
		rows << row
		start = end + 1
	}
}

fn service_status_json(reply string, format ServiceStatusFormat) !string {
	mut rows := []ServiceStatusRow{cap: sessioncore.max_services}
	defer { unsafe { rows.free() } }
	parse_service_status(reply, format.detailed, mut rows)!
	return json2.encode(ServiceStatusReport{ services: rows })
}

fn print_service_status(detailed bool) ! {
	reply := if detailed { sessionipc.service_status_detail()! } else { sessionipc.service_status()! }
	defer { unsafe { reply.free() } }
	snapshot := service_status_json(reply, detailed: detailed)!
	defer { unsafe { snapshot.free() } }
	println(snapshot)
}
