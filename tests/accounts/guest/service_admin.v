// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import os
import sessioncore

fn service_admin_worker() {
	os.write_file('/home/sam/service-admin-worker-owner', C.getuid().str()) or { exit(1) }
	if os.exists('/home/sam/.service-admin-exit') { exit(23) }
	idle()
}

fn scenario_service_admin(mut t Test) {
	db := t.make_accounts()
	owner := must_user(db, 'sam')
	other := must_user(db, 'alex')
	sessioncore.make_runtime_directory(owner) or {
		t.check(false, 'ordinary runtime directory: ${err}')
		return
	}
	t.start_authd()
	fixture := spawn run(['/usr/bin/service-admin-fixture'], sam_password + '\n', db, owner)
	for _ in 0 .. 500 {
		if os.exists(owner.home + '/.service-status-ready') { break }
		C.usleep(20_000)
	}
	if t.check(os.exists(owner.home + '/.service-status-ready'), 'ordinary broker ready for status isolation check') {
		command := ['/usr/bin/vinix-session', '--service-status-json']
		root_status := run(command, '', none, none)
		other_status := run(command, '', db, other)
		t.check(root_status.status == 1 && other_status.status == 1
			&& !root_status.output.contains('"services"') && !other_status.output.contains('"services"'),
			'root and another UID receive no status from the ordinary broker')
		detail_command := [admin_program, 'services', 'status-detail-json']
		root_detail := run(detail_command, '', none, none)
		other_detail := run(detail_command, '', db, other)
		t.check(root_detail.status == 1 && other_detail.status == 1
			&& !root_detail.output.contains('"services"') && !other_detail.output.contains('"services"'),
			'root and another UID receive no detailed status from the ordinary broker')
		dependency_command := [admin_program, 'services', 'dependencies-json', 'fixture.service']
		root_dependencies := run(dependency_command, '', none, none)
		other_dependencies := run(dependency_command, '', db, other)
		t.check(root_dependencies.status == 1 && other_dependencies.status == 1
			&& !root_dependencies.output.contains('"dependencies"') && !other_dependencies.output.contains('"dependencies"'),
			'root and another UID receive no service dependencies from the ordinary broker')
		log_command := [admin_program, 'services', 'logs-json', 'fixture.service', '2']
		root_log := run(log_command, '', none, none)
		other_log := run(log_command, '', db, other)
		t.check(root_log.status == 1 && other_log.status == 1
			&& !root_log.output.contains('"text"') && !other_log.output.contains('"text"'),
			'root and another UID receive no log report from the ordinary broker')
		count_command := [admin_program, 'services', 'export-log-counts', 'fixture.service', '2']
		root_counts := run(count_command, '', none, none)
		other_counts := run(count_command, '', db, other)
		t.check(root_counts.status == 1 && other_counts.status == 1
			&& !root_counts.output.contains('"lines"') && !other_counts.output.contains('"lines"'),
			'root and another UID receive no log counts from the ordinary broker')
		os.write_file(owner.home + '/.service-status-checked', 'checked') or {
			t.check(false, 'could not release the service fixture: ${err.msg()}')
		}
	}
	result := fixture.wait()
	if !t.check(result.status == 0, 'ordinary terminal service lifecycle and persistence: ${result.output}') {
		return
	}
	t.info('Service status JSON checked live state, configured and requested flags, and caller isolation')
	if result.output.contains('administrative service status JSON matches the direct command') {
		t.info('Administrative service status JSON matched the direct command')
	}
	if result.output.contains('administrative service log JSON matched the direct command') {
		t.info('Service log JSON checked the private tail, byte limit and caller isolation')
	}
	if result.output.contains('administrative service log counts verified privacy, emptiness, bounds and clipping') {
		t.info('Service log counts checked the private tail, clipping and caller isolation')
	}
	if result.output.contains('service restart status checked wait status, retry budget and live backoff') {
		t.info('Service restart status checked wait status, retry budget, live backoff and caller isolation')
	}
	if result.output.contains('service dependencies checked a stopped transitive provider, recovery, and subsequent stop') {
		t.info('Service dependencies checked a transitive provider stop, recovery and caller isolation')
	}
	if result.output.contains('service restart replaced the provider and its consumers with a byte-identical registry') {
		t.info('Authenticated service restart replaced the provider and its consumers without changing saved configuration')
	}
	log := read_text('/var/log/vinix/auth.log')
	for operation in ['start', 'stop', 'restart', 'enable', 'disable'] {
		t.check(log.contains('uid=${owner.uid} run session-service-${operation} as sam: exit 0'),
			'authenticated service ${operation} audit record')
	}
	for operation in ['start', 'restart'] {
		t.check(log.contains('uid=${owner.uid} run session-service-${operation}: denied: wrong password'),
			'denied service ${operation} audit record')
	}
	t.check(!log.contains(sam_password), 'service audit does not record passwords')
}
