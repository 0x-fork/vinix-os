// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.sessioncore
import desktop.sessionipc
import json2

struct ServiceDependencyRow {
	name      string
	state     string
	requested bool
	ready     bool
}

struct ServiceDependenciesReport {
	version            int = 1
	service            string
	state              string
	requested          bool
	dependencies_ready bool
	dependencies       []ServiceDependencyRow
}

fn service_dependency_fields(line string) !sessioncore.Fields {
	fields := sessioncore.fields(line)!
	if fields.count != 4 || !sessioncore.identifier(fields.values[0])
		|| !valid_service_state(fields.values[1]) || fields.values[2] !in ['0', '1']! {
		return error('invalid service dependency row')
	}
	return fields
}

fn service_dependencies_json(name string, reply string) !string {
	header := sessioncore.service_dependencies_header
	if !reply.starts_with(header) || !reply.ends_with('\n')
		|| reply.len > sessioncore.service_dependencies_reply_limit {
		return error('service dependencies unavailable or rejected by the session broker')
	}
	first_end := reply.index_after('\n', header.len) or { return error('missing service dependency status') }
	selected := service_dependency_fields(unsafe { tos(&reply.str[header.len], first_end - header.len) })!
	if selected.values[0] != name { return error('service dependency reply has the wrong service') }
	count := int(sessioncore.number(selected.values[3], 0, sessioncore.max_services - 1)!)
	mut rows := []ServiceDependencyRow{cap: count}
	defer { unsafe { rows.free() } }
	mut start := first_end + 1
	mut ready := true
	for end in start .. reply.len {
		if reply[end] != `\n` { continue }
		if rows.len == count { return error('too many service dependencies') }
		fields := service_dependency_fields(unsafe { tos(&reply.str[start], end - start) })!
		provider, state, requested, readiness := fields.values[0], fields.values[1], fields.values[2], fields.values[3]
		if readiness !in ['0', '1']! || (readiness == '1' && (state != 'running' || requested != '1'))
			|| provider == name || rows.any(it.name == provider) {
			return error('invalid service dependency status')
		}
		rows << ServiceDependencyRow{provider, state, requested == '1', readiness == '1'}
		ready = ready && readiness == '1'
		start = end + 1
	}
	if rows.len != count { return error('incomplete service dependency reply') }
	return json2.encode(ServiceDependenciesReport{
		service: name
		state: selected.values[1]
		requested: selected.values[2] == '1'
		dependencies_ready: ready
		dependencies: rows
	})
}

fn print_service_dependencies(name string) ! {
	reply := sessionipc.service_dependencies(name)!
	defer { unsafe { reply.free() } }
	snapshot := service_dependencies_json(name, reply)!
	defer { unsafe { snapshot.free() } }
	println(snapshot)
}
