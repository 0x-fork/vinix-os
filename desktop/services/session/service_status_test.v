// SPDX-License-Identifier: GPL-2.0-or-later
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
