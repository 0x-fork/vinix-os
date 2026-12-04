// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.sessioncore

fn test_service_dependencies_json_preserves_direct_and_transitive_readiness() ! {
	header := sessioncore.service_dependencies_header
	selected := 'consumer\tstopped\t1\t2\n'
	table := header + selected + 'bridge\trunning\t1\t0\nclock\trunning\t1\t1\n'
	assert service_dependencies_json('consumer', table)! == '{"version":1,"service":"consumer","state":"stopped","requested":true,"dependencies_ready":false,"dependencies":[{"name":"bridge","state":"running","requested":true,"ready":false},{"name":"clock","state":"running","requested":true,"ready":true}]}'
	assert service_dependencies_json('clock', header + 'clock\trunning\t1\t0\n')! == '{"version":1,"service":"clock","state":"running","requested":true,"dependencies_ready":true,"dependencies":[]}'
}

fn test_service_dependencies_json_refuses_partial_or_invalid_replies() {
	header := sessioncore.service_dependencies_header
	selected := header + 'consumer\tstopped\t1\t1\n'
	for reply in [header, selected, selected + 'provider\trunning\t1\t1',
		selected + 'provider\tstopped\t1\t1\n', selected + 'provider\trunning\t0\t1\n',
		selected + 'provider\trunning\t2\t0\n', selected + 'provider\tdead\t1\t0\n',
		selected + 'provider\trunning\t1\t2\n', selected + 'consumer\tstopped\t1\t0\n',
		selected + 'bad/name\trunning\t1\t1\n', selected + 'p\trunning\t1\t1\n'.repeat(2),
		header + 'consumer\tstopped\t1\t2\n' + 'p\trunning\t1\t1\n'.repeat(2),
		header + 'another\trunning\t1\t0\n', header + 'consumer\tstopped\t1\t32\n',
		selected + 'p'.repeat(sessioncore.service_dependencies_reply_limit) + '\n'] {
		if _ := service_dependencies_json('consumer', reply) { assert false, reply }
	}
}
