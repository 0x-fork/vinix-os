// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.sessioncore

fn test_service_status_json_preserves_configured_and_requested_state() ! {
	table := sessioncore.service_status_header + 'dependency\trunning\t0\t1\t335\n' +
		'waiting.service\tstopped\t1\t1\t0\n' +
		'disabled\tstopped\t1\t0\t0\n'
	assert service_status_json(table)! == '{"version":1,"services":[{"name":"dependency","state":"running","enabled":false,"requested":true,"pid":335},{"name":"waiting.service","state":"stopped","enabled":true,"requested":true,"pid":0},{"name":"disabled","state":"stopped","enabled":true,"requested":false,"pid":0}]}'
	assert service_status_json(sessioncore.service_status_header)! == '{"version":1,"services":[]}'
}

fn test_service_status_json_accepts_each_supervisor_state() ! {
	for state in ['starting', 'stopping', 'backoff', 'failed'] {
		row := service_status_json(sessioncore.service_status_header + 'worker\t${state}\t1\t1\t0\n')!
		assert row.contains('"state":"${state}"')
	}
}

fn test_service_wait_uses_the_exact_row_from_a_complete_verified_reply() ! {
	header := sessioncore.service_status_header
	neighbor := 'worker-extra\trunning\t1\t1\t335\n'
	selected := 'worker\tstopping\t1\t0\t337\n'
	row := service_wait_row(header + neighbor + selected, 'worker')!
	assert row == ServiceStatusRow{name: 'worker', state: 'stopping', enabled: true, pid: 337}
	for invalid in [header + neighbor, header + selected + selected,
		header + selected + 'broken service row\n', header + selected.trim_right('\n')] {
		if _ := service_wait_row(invalid, 'worker') {
			assert false, 'accepted a missing or unverified service status'
		}
	}
}

fn test_service_status_json_rejects_incomplete_or_invalid_snapshots() {
	header := sessioncore.service_status_header
	row := 'worker\trunning\t1\t1\t335\n'
	for record in [
		'',
		'NAME\tSTATE\tENABLED\tPID\n',
		'error\tinvalid request',
		header + 'worker\trunning\t1\t1\t335',
		header + 'worker\trunning\t1\t1\t335\tadditional\n',
		header + '\n',
		header + row + row,
		header + 'worker\tunknown\t1\t1\t335\n',
		header + 'bad/name\trunning\t1\t1\t335\n',
		header + 'bad\x00name\trunning\t1\t1\t335\n',
		header + 'worker\trunning\t2\t1\t335\n',
		header + 'worker\trunning\t1\ttrue\t335\n',
		header + 'worker\trunning\t1\t1\t-1\n',
		header + 'worker\trunning\t1\t1\t2147483648\n',
	] {
		if _ := service_status_json(record) {
			assert false, 'accepted an invalid service status reply'
		}
	}
	mut full := header
	for id in 0 .. sessioncore.max_services {
		full += 'worker${id}\trunning\t1\t1\t${335 + id}\n'
	}
	if _ := service_status_json(full + row) {
		assert false, 'accepted more services than the broker permits'
	}
}

fn test_detailed_service_status_json_preserves_wait_status_and_backoff() ! {
	header := sessioncore.service_status_detail_header
	assert service_status_json(header, detailed: true)! == '{"version":1,"services":[]}'
	initial := header + 'initial\tstopped\t0\t0\t0\tnone\t-\t0\t5\t-\n'
	assert service_status_json(initial, detailed: true)! == '{"version":1,"services":[{"name":"initial","state":"stopped","enabled":false,"requested":false,"pid":0,"last_outcome":"none","restart_budget_used":0,"restart_limit":5}]}'
	waiting := header + 'worker\tbackoff\t1\t1\t0\twait_status\t0\t1\t5\t0\n'
	assert service_status_json(waiting, detailed: true)! == '{"version":1,"services":[{"name":"worker","state":"backoff","enabled":true,"requested":true,"pid":0,"last_outcome":"wait_status","last_wait_status":0,"restart_budget_used":1,"restart_limit":5,"backoff_remaining_ms":0}]}'
	failed := header + 'worker\tfailed\t1\t1\t0\tlaunch_failed\t-\t6\t5\t-\n'
	assert service_status_json(failed, detailed: true)! == '{"version":1,"services":[{"name":"worker","state":"failed","enabled":true,"requested":true,"pid":0,"last_outcome":"launch_failed","restart_budget_used":6,"restart_limit":5}]}'
}

fn test_detailed_service_status_parser_rejects_malformed_or_mixed_protocols() {
	header := sessioncore.service_status_detail_header
	row := 'worker\tbackoff\t1\t1\t0\twait_status\t512\t1\t5\t432\n'
	for record in [
		sessioncore.service_status_header + 'worker\tstopped\t1\t1\t0\n',
		header + row + row,
		header + row.trim_right('\n'),
		header + 'worker\tbackoff\t1\t1\t0\tunknown\t512\t1\t5\t432\n',
		header + 'worker\tbackoff\t1\t1\t0\tnone\t0\t1\t5\t432\n',
		header + 'worker\tbackoff\t1\t1\t0\twait_status\t-\t1\t5\t432\n',
		header + 'worker\tbackoff\t1\t1\t0\twait_status\t65536\t1\t5\t432\n',
		header + 'worker\tbackoff\t1\t1\t0\twait_status\t512\t7\t5\t432\n',
		header + 'worker\tbackoff\t1\t1\t0\twait_status\t512\t1\t101\t432\n',
		header + 'worker\tbackoff\t1\t1\t0\twait_status\t512\t1\t5\t60001\n',
		header + 'worker\tbackoff\t1\t1\t0\twait_status\t512\t1\t5\t-\n',
		header + 'worker\tfailed\t1\t1\t0\twait_status\t512\t1\t5\t0\n',
	] {
		if _ := service_status_json(record, detailed: true) {
			assert false, 'accepted an invalid detailed service status reply'
		}
	}
	if _ := service_status_json(header + row) {
		assert false, 'accepted a detailed reply using the existing protocol'
	}
}
