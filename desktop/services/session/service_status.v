// SPDX-License-Identifier: GPL-2.0-or-later
module main

import desktop.sessioncore
import json2

struct ServiceStatusRow {
	name      string
	state     string
	enabled   bool
	requested bool
	pid       int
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

fn parse_service_status_row(line string) !ServiceStatusRow {
	fields := sessioncore.fields(line)!
	if fields.count != 5 {
		return error('invalid service status row')
	}
	name, state, enabled, requested, pid := fields.values[0], fields.values[1], fields.values[2], fields.values[3], fields.values[4]
	if !sessioncore.identifier(name) || !valid_service_state(state)
		|| enabled !in ['0', '1']! || requested !in ['0', '1']! {
		return error('invalid service status row')
	}
	return ServiceStatusRow{name, state, enabled == '1', requested == '1', int(sessioncore.number(pid, 0, 2147483647)!)}
}

fn service_status_json(reply string) !string {
	if !reply.starts_with(sessioncore.service_status_header) || !reply.ends_with('\n') {
		return error('invalid service status reply')
	}
	mut rows := []ServiceStatusRow{cap: sessioncore.max_services}
	defer { unsafe { rows.free() } }
	mut start := sessioncore.service_status_header.len
	for end in start .. reply.len {
		if reply[end] != `\n` { continue }
		if rows.len == sessioncore.max_services { return error('too many service status rows') }
		row := parse_service_status_row(unsafe { tos(&reply.str[start], end - start) })!
		if rows.any(it.name == row.name) { return error('duplicate service status row') }
		rows << row
		start = end + 1
	}
	return json2.encode(ServiceStatusReport{ services: rows })
}
