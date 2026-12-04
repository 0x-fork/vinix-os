// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module admincli

fn test_fixed_arguments_for_reviewed_changes() ! {
	path := '/home/admin/managed policy.json'
	fingerprint := '1'.repeat(64)
	policy := find(['policy', 'apply', fingerprint, path])!
	assert policy.program == packages
	assert policy.argv([fingerprint, path], false) == ['admin', 'policy-apply', fingerprint, path]
	assert policy.argv([fingerprint, path], true) == ['policy-apply', fingerprint, path]
	upgrade := find(['updates', 'apply-upgrade', fingerprint])!
	assert upgrade.argv([fingerprint], false) == ['admin', 'apply', fingerprint, 'upgrade']
	assert upgrade.argv([fingerprint], true) == ['apply', fingerprint, 'upgrade']
}

fn test_only_a_discoverable_command_with_the_right_arity_is_admitted() ! {
	for args in [['users'], ['users', 'sudo', 'id'], ['users', 'list-json', '10'],
		['users', 'list-json-after'], ['users', 'list-json-after', '1', '2'], ['services', 'list', 'service.enable'],
		['storage', 'create', '/dev/vda'], ['network', 'hostname', 'a', 'b'],
		['storage', 'mounts-json', '/proc/1/mountinfo'], ['storage', 'status-json'],
		['storage', 'mounts-capacity-json', '/proc/1/mountinfo'],
		['storage', 'capacity-json'], ['storage', 'capacity-json', '/tmp', 'extra'],
		['storage', 'capacity-interval-json', '/tmp'], ['storage', 'capacity-interval-json', '/tmp', '1', 'extra'],
		['storage', 'status-json', '/dev/vda', 'other'], ['storage', 'health-json'],
		['storage', 'health-json', '/dev/vda', 'other'],
		['storage', 'review-map-json', '/dev/vda', '0', '1048576', '4096'],
		['storage', 'review-grow-json', '/dev/mapper/vinix0'],
		['storage', 'review-remove-json', '/dev/mapper/vinix0', 'other'],
		['diagnostics', 'watch-boot'], ['diagnostics', 'inspect'], ['diagnostics', 'inspect', '1', '2'],
		['diagnostics', 'process-cpu-json'], ['diagnostics', 'process-cpu-json', '1', '2'],
		['diagnostics', 'process-cpu-delta-json', '1'], ['diagnostics', 'process-cpu-delta-json', '1', '2', '--system'],
		['diagnostics', 'process-resident-json'], ['diagnostics', 'process-resident-json', '1', '2'],
		['diagnostics', 'process-resident-delta-json', '1'], ['diagnostics', 'process-resident-delta-json', '1', '2', '--system'],
		['diagnostics', 'process-page-faults-json'], ['diagnostics', 'process-page-faults-json', '1', '2'],
		['diagnostics', 'process-page-faults-delta-json', '1'], ['diagnostics', 'process-page-faults-delta-json', '1', '2', '--system'],
		['diagnostics', 'process-io-json'], ['diagnostics', 'process-io-json', '1', '2'],
		['diagnostics', 'process-group-json'], ['diagnostics', 'process-group-json', '1', '/tmp/cgroup'],
		['diagnostics', 'process-group-placement-json'], ['diagnostics', 'process-group-placement-json', '1', '/tmp/cgroup'],
		['diagnostics', 'process-group-memory-json'], ['diagnostics', 'process-group-memory-json', '1', '/tmp/cgroup'],
		['diagnostics', 'process-group-topology-json'], ['diagnostics', 'process-group-topology-json', '1', '/tmp/cgroup'],
		['diagnostics', 'process-group-io-limits-json'], ['diagnostics', 'process-group-io-limits-json', '1', '/tmp/cgroup'],
		['diagnostics', 'process-group-delta-json', '1'], ['diagnostics', 'process-group-delta-json', '1', '1', '/tmp'],
		['diagnostics', 'wait-process-group-pressure', '1'],
		['diagnostics', 'wait-process-group-pressure', '1', '1', '--system'],
		['diagnostics', 'observe-process-group-pressure', '1', '1'],
		['diagnostics', 'observe-process-group-pressure', '1', '1', '2', '/tmp'],
		['diagnostics', 'observe-process-group-pressure-for', '1', '1', '2'],
		['diagnostics', 'observe-process-group-pressure-for', '1', '1', '2', 'cpu', '/tmp'],
		['diagnostics', 'export-process-group-pressure', '1', '1'],
		['diagnostics', 'export-process-group-pressure', '1', '1', '2', '--system'],
		['diagnostics', 'process-exits-json', '--system'], ['diagnostics', 'process-exits-json', '/dev/process-exits'],
		['diagnostics', 'export-process-exits', '--system'],
		['diagnostics', 'export-process-exits', '--uptime-from-ms', '1'],
		['diagnostics', 'process-io-delta-json', '1'], ['diagnostics', 'process-io-delta-json', '1', '2', '--system'],
		['diagnostics', 'tail'], ['diagnostics', 'tail', '1', '--system'],
		['diagnostics', 'export-last'], ['diagnostics', 'export-last', '1', '--system'],
		['diagnostics', 'export-auth-audit', '/var/log/vinix/auth.log'],
		['diagnostics', 'boots', '--system'], ['diagnostics', 'boots', '--kind', 'boot_started'],
		['diagnostics', 'retention', '--system'], ['diagnostics', 'retention', '--session'],
		['diagnostics', 'memory-json', '/tmp/meminfo'],
		['diagnostics', 'cpu-json'], ['diagnostics', 'cpu-json', '1', '/tmp/stat'],
		['diagnostics', 'system-io-json'], ['diagnostics', 'system-io-json', '1', '/tmp/activity_io'],
		['diagnostics', 'boot-status', '--previous-boot'],
		['diagnostics', 'compare-boot-status', '--current-vs-previous'],
		['diagnostics', 'boot-status-history'], ['diagnostics', 'boot-status-history', '1', '--session'],
		['diagnostics', 'export-boot-status'], ['diagnostics', 'export-boot-status', '1', '--session'],
		['diagnostics', 'compare-boots', 'one'], ['diagnostics', 'compare-boots', 'one', 'two', '--system'],
		['diagnostics', 'compare-boots', '--current-vs-previous', '--session'],
		['diagnostics', 'compare-timelines', 'one', 'two', '1000'],
		['diagnostics', 'compare-timelines', 'one', 'two', '1000', '3', '--system'],
		['diagnostics', 'compare-timelines', '--current-vs-previous', '1000', '3', '--session'],
		['diagnostics', 'export-timeline', '1000'], ['diagnostics', 'export-timeline', '1000', '3', '--session'],
		['diagnostics', 'follow'], ['diagnostics', 'follow', '1', '--system'],
		['diagnostics', 'desktop-health', '1000'], ['network', 'interfaces', 'eth0'],
		['network', 'routes', 'eth0'],
		['network', 'status-json', '/proc/net/dev'], ['network', 'snapshot-json', 'unexpected'],
		['network', 'export-summary', 'eth0'], ['network', 'export-tcp-listeners', '/proc/net/tcp'],
		['network', 'tcp-listeners-json', '22'],
		['network', 'interface-snapshot-json'], ['network', 'interface-snapshot-json', 'eth0', 'extra'],
		['network', 'traffic-delta-json'], ['network', 'traffic-delta-json', '1', '/proc/net/dev'],
		['network', 'interface-traffic-delta-json', 'eth0'],
		['network', 'interface-traffic-delta-json', 'eth0', '1', 'unexpected'],
		['network', 'dns-json', '/etc/resolv.conf'], ['network', 'dns-review-static-json'],
		['network', 'dns-review-static-json', '127.0.0.1', '::1'],
		['network', 'dns-review-dhcp-json', '127.0.0.1'],
		['network', 'hosts-json', '/etc/hosts'], ['network', 'hosts-review-set-json', 'example.test'],
		['network', 'hosts-review-remove-json', 'example.test', '192.0.2.1'],
		['updates', 'status-json', '--system'],
		['network', 'ipv4-profile-json', 'eth1'], ['network', 'ipv4-profile-review-json'],
		['network', 'ipv4-profile-review-json', 'one', 'two'],
		['network', 'ipv4-profile-cancel'], ['network', 'ipv4-profile-cancel', 'one', 'two'],
		['network', 'ipv4-profile-trial-status', 'one'], ['network', 'ipv4-profile-trial-status-json', 'one'],
		['diagnostics', 'desktop-health-receipt'], ['diagnostics', 'desktop-health-receipt', 'challenge', '1000'],
		['diagnostics', 'observe', '1'], ['diagnostics', 'observe', '1', '2', '3'],
		['diagnostics', 'observe-summary', '1'], ['diagnostics', 'observe-summary', '1', '2', '--stack'],
		['diagnostics', 'stack'], ['diagnostics', 'stack', '1', '--thread', '2'],
		['diagnostics', 'failures', '--system'], ['diagnostics', 'export-failures', '--system'],
		['diagnostics', 'crashes', '42'], ['diagnostics', 'export-crashes', '--system'],
		['services', 'start'], ['services', 'stop', 'owner', 'name'], ['services', 'logs', 'clock-sync'],
		['services', 'logs-json', 'clock-sync'], ['services', 'logs-json', 'clock-sync', '2', 'other'],
		['services', 'export-log-counts', 'clock-sync'], ['services', 'export-log-counts', 'clock-sync', '2', 'other'],
		['services', 'ssh-check', '/etc/ssh/custom.conf'], ['services', 'ssh-status-json', 'sshd'],
		['services', 'audit-status-json', '--directory'], ['services', 'audit-retention-json', '--directory'],
		['services', 'audit-flush-json', '--source'], ['services', 'audit-flush-json', '--directory'],
		['services', 'status-json', 'clock-sync'],
		['services', 'status-detail-json', 'clock-sync'], ['services', 'dependencies-json'],
		['services', 'wait-json', 'clock-sync', 'running'],
		['services', 'wait-json', 'clock-sync', 'running', '1', '--system'],
		['services', 'dependencies-json', 'clock-sync', 'other']] {
		find(args) or { continue }
		assert false, 'accepted ${args}'
	}
	for command in commands {
		assert find([command.group, command.verb, ...command.parameters])! == command
	}
}

fn test_service_logs_json_uses_the_callers_session() ! {
	command := find(['services', 'logs-json', 'clock-sync', '2'])!
	assert command.program == '/usr/bin/vinix-session'
	assert command.argv(['clock-sync', '2'], false) == ['--service-logs-json', 'clock-sync', '2']
}

fn test_service_log_counts_use_the_callers_session() ! {
	command := find(['services', 'export-log-counts', 'clock-sync', '2'])!
	assert command.program == '/usr/bin/vinix-session' && !command.approves
	assert command.argv(['clock-sync', '2'], false) == ['--service-export-log-counts', 'clock-sync', '2']
}

fn test_process_exit_metrics_uses_the_callers_permissions() ! {
	command := find(['diagnostics', 'process-exits-json'])!
	assert command.program == '/usr/bin/vinix-diagnostics'
	assert !command.approves
	assert command.argv([], false) == ['process-exits-json']
	assert command.argv([], true) == ['process-exits-json']
	export := find(['diagnostics', 'export-process-exits'])!
	assert export.program == command.program
	assert !export.approves
	assert export.argv([], false) == ['export-process-exits']
}

fn test_process_group_uses_the_callers_permissions() ! {
	command := find(['diagnostics', 'process-group-json', '42'])!
	assert command.program == '/usr/bin/vinix-diagnostics'
	assert !command.approves
	assert command.argv(['42'], false) == ['process-group-json', '42']
	assert command.argv(['42'], true) == ['process-group-json', '42']
	interval := find(['diagnostics', 'process-group-delta-json', '42', '2'])!
	assert interval.program == command.program
	assert !interval.approves
	assert interval.argv(['42', '2'], false) == ['process-group-delta-json', '42', '2']
	for verb in ['wait-process-group-pressure', 'observe-process-group-pressure', 'export-process-group-pressure'] {
		args := if verb == 'wait-process-group-pressure' { ['42', '2'] } else { ['42', '2', '3'] }
		pressure := find(['diagnostics', verb, ...args])!
		assert pressure.program == command.program && !pressure.approves
		assert pressure.argv(args, false) == [verb, ...args]
		assert pressure.argv(args, true) == [verb, ...args]
	}
	args := ['observe-process-group-pressure-for', '42', '2', '3', 'cpu']
	filtered := find(['diagnostics', ...args])!
	assert filtered.program == command.program && !filtered.approves
	assert filtered.argv(args[1..], false) == args
	assert filtered.argv(args[1..], true) == args
}

fn test_service_detailed_status_uses_the_callers_session() ! {
	command := find(['services', 'status-detail-json'])!
	assert command.program == '/usr/bin/vinix-session'
	assert command.argv([], false) == ['--service-status-detail-json']
	assert command.argv([], true) == ['--service-status-detail-json']
}

fn test_service_wait_uses_the_callers_session() ! {
	args := ['clock-sync', 'running', '5']
	command := find(['services', 'wait-json', ...args])!
	assert command.program == '/usr/bin/vinix-session' && !command.approves
	assert command.argv(args, false) == ['--service-wait-json', ...args]
	assert command.argv(args, true) == ['--service-wait-json', ...args]
}

fn test_service_dependencies_uses_the_callers_session() ! {
	command := find(['services', 'dependencies-json', 'clock-sync'])!
	assert command.program == '/usr/bin/vinix-session'
	assert command.argv(['clock-sync'], false) == ['--service-dependencies-json', 'clock-sync']
	assert command.argv(['clock-sync'], true) == ['--service-dependencies-json', 'clock-sync']
}

fn test_current_boot_status_uses_the_callers_credentials() ! {
	command := find(['diagnostics', 'boot-status'])!
	assert command.program == '/usr/bin/vinix-diagnostics'
	assert command.argv([], false) == ['boot-status']
	assert command.argv([], true) == ['boot-status']
	pair := find(['diagnostics', 'compare-boot-status'])!
	assert pair.program == command.program && !pair.approves
	assert pair.argv([], false) == ['compare-boot-status']
	assert pair.argv([], true) == ['compare-boot-status']
	history := find(['diagnostics', 'boot-status-history', '4'])!
	assert history.program == pair.program && !history.approves
	assert history.argv(['4'], false) == ['boot-status-history', '4']
	counts := find(['diagnostics', 'export-boot-status', '4'])!
	assert counts.program == command.program && !counts.approves
	assert counts.argv(['4'], false) == ['export-boot-status', '4']
	assert counts.argv(['4'], true) == ['export-boot-status', '4']
}

fn test_account_inventory_uses_the_fixed_administrator_action() ! {
	first := find(['users', 'list-json'])!
	assert first.program == auth && first.argv([], false) == ['run', 'account-list-json', '0']
	after := find(['users', 'list-json-after', '1007'])!
	assert after.program == auth && after.argv(['1007'], true) == ['run', 'account-list-json', '1007']
}

fn test_mount_inventory_runs_with_the_callers_credentials() ! {
	for name in ['mounts-json', 'mounts-capacity-json'] {
		mounts := find(['storage', name])!
		assert mounts.program == '/usr/sbin/vinix-system'
		assert mounts.argv([], false) == [name]
		assert mounts.argv([], true) == [name]
	}
}

fn test_filesystem_capacity_uses_the_callers_path_and_credentials() ! {
	path := '/path with spaces'
	command := find(['storage', 'capacity-json', path])!
	assert command.program == '/usr/sbin/vinix-system'
	assert command.argv([path], false) == ['filesystem-capacity-json', path]
	assert command.argv([path], true) == ['filesystem-capacity-json', path]
	interval := find(['storage', 'capacity-interval-json', path, '1'])!
	assert interval.program == command.program && !interval.approves
	assert interval.argv([path, '1'], false) == ['filesystem-capacity-interval-json', path, '1']
	assert interval.argv([path, '1'], true) == ['filesystem-capacity-interval-json', path, '1']
}

fn test_block_status_json_runs_with_the_callers_credentials() ! {
	device := '/dev/mapper/vinix3'
	command := find(['storage', 'status-json', device])!
	assert command.program == '/usr/sbin/vinix-volume'
	assert command.argv([device], false) == ['status-json', device]
	assert command.argv([device], true) == ['status-json', device]
}

fn test_block_health_json_runs_with_the_callers_credentials() ! {
	device := '/dev/sd0'
	command := find(['storage', 'health-json', device])!
	assert command.program == '/usr/sbin/vinix-volume'
	assert command.argv([device], false) == ['health-json', device]
	assert command.argv([device], true) == ['health-json', device]
}

fn test_mapping_review_json_runs_with_the_callers_credentials() ! {
	for review in [
		['review-map-json', '/dev/vda', '0', '1048576', '4096', 'ro'],
		['review-grow-json', '/dev/mapper/vinix0', '8192'],
		['review-remove-json', '/dev/mapper/vinix0'],
	] {
		command := find(['storage', ...review])!
		assert command.program == '/usr/sbin/vinix-volume'
		assert command.argv(review[1..], false) == review
		assert command.argv(review[1..], true) == review
	}
}

fn test_ssh_check_uses_the_fixed_administrator_action() ! {
	command := find(['services', 'ssh-check'])!
	assert command.program == auth
	assert command.argv([], true) == ['run', 'system-ssh-check']
	assert command.argv([], false) == ['run', 'system-ssh-check']
}

fn test_ssh_status_json_uses_the_fixed_administrator_action() ! {
	command := find(['services', 'ssh-status-json'])!
	assert command.program == auth
	assert command.argv([], true) == ['run', 'system-ssh-status-json']
	assert command.argv([], false) == ['run', 'system-ssh-status-json']
}

fn test_audit_json_commands_use_fixed_administrator_actions() ! {
	for verb in ['audit-status-json', 'audit-retention-json', 'audit-flush-json'] {
		command := find(['services', verb])!
		assert command.program == auth
		assert command.argv([], true) == ['run', 'system-${verb}']
		assert command.argv([], false) == ['run', 'system-${verb}']
	}
}

fn test_process_inspection_runs_with_the_callers_credentials() ! {
	for verb in ['inspect', 'stack', 'process-io-json', 'process-page-faults-json', 'process-cpu-json',
		'process-resident-json', 'process-group-placement-json', 'process-group-memory-json',
		'process-group-topology-json', 'process-group-io-limits-json'] {
		command := find(['diagnostics', verb, '42'])!
		assert command.program == '/usr/bin/vinix-diagnostics'
		assert command.argv(['42'], false) == [verb, '42']
		assert command.argv(['42'], true) == [verb, '42']
	}
	for verb in ['observe', 'observe-summary', 'process-io-delta-json', 'process-page-faults-delta-json',
		'process-cpu-delta-json', 'process-resident-delta-json'] {
		observation := find(['diagnostics', verb, '42', '3'])!
		assert observation.program == '/usr/bin/vinix-diagnostics'
		assert observation.argv(['42', '3'], false) == [verb, '42', '3']
		assert observation.argv(['42', '3'], true) == [verb, '42', '3']
	}
	for verb in ['failures', 'export-failures', 'crashes', 'export-crashes'] {
		command := find(['diagnostics', verb])!
		assert command.program == '/usr/bin/vinix-diagnostics'
		assert command.argv([], false) == [verb]
	}
}

fn test_memory_report_runs_with_the_callers_credentials() ! {
	command := find(['diagnostics', 'memory-json'])!
	assert command.program == '/usr/bin/vinix-diagnostics'
	assert command.argv([], false) == ['memory-json']
	assert command.argv([], true) == ['memory-json']
}

fn test_cpu_report_runs_with_the_callers_credentials() ! {
	command := find(['diagnostics', 'cpu-json', '1'])!
	assert command.program == '/usr/bin/vinix-diagnostics'
	assert command.argv(['1'], false) == ['cpu-json', '1']
	assert command.argv(['1'], true) == ['cpu-json', '1']
}

fn test_system_io_report_runs_with_the_callers_credentials() ! {
	command := find(['diagnostics', 'system-io-json', '1'])!
	assert command.program == '/usr/bin/vinix-diagnostics'
	assert command.argv(['1'], false) == ['system-io-json', '1']
	assert command.argv(['1'], true) == ['system-io-json', '1']
}

fn test_journal_readers_run_with_the_callers_credentials() ! {
	for verb in ['tail', 'follow'] {
		command := find(['diagnostics', verb, '3'])!
		assert command.program == '/usr/bin/vinix-diagnostics'
		assert command.argv(['3'], false) == [verb, '3']
		assert command.argv(['3'], true) == [verb, '3']
	}
	boots := find(['diagnostics', 'boots'])!
	assert boots.program == '/usr/bin/vinix-diagnostics'
	assert boots.argv([], false) == ['boots']
	assert boots.argv([], true) == ['boots']
	retention := find(['diagnostics', 'retention'])!
	assert retention.program == '/usr/bin/vinix-diagnostics'
	assert retention.argv([], false) == ['retention']
	assert retention.argv([], true) == ['retention']
	ids := ['00112233-4455-4677-8899-aabbccddeeff', 'fedcba98-7654-4321-a234-56789abcdef0']
	compare := find(['diagnostics', 'compare-boots', ...ids])!
	assert compare.program == '/usr/bin/vinix-diagnostics'
	assert compare.argv(ids, false) == ['compare-boots', ...ids]
	assert compare.argv(ids, true) == ['compare-boots', ...ids]
	for verb in ['export-timeline', 'compare-timelines'] {
		arguments := if verb == 'export-timeline' { ['1000', '3'] } else { [...ids, '1000', '3'] }
		timeline := find(['diagnostics', verb, ...arguments])!
		assert timeline.program == '/usr/bin/vinix-diagnostics'
		assert timeline.argv(arguments, false) == [verb, ...arguments]
		assert timeline.argv(arguments, true) == [verb, ...arguments]
	}
	recent := find(['diagnostics', 'export-last', '3'])!
	assert recent.program == '/usr/bin/vinix-diagnostics'
	assert recent.argv(['3'], false) == ['export', '--last', '3']
	assert recent.argv(['3'], true) == ['export', '--last', '3']
}

fn test_authentication_audit_export_uses_an_administrator_action() ! {
	command := find(['diagnostics', 'export-auth-audit'])!
	assert command.program == auth
	assert command.argv([], false) == ['run', 'auth-audit-export']
	assert command.argv([], true) == ['run', 'auth-audit-export']
}

fn test_desktop_health_runs_in_the_callers_session() ! {
	command := find(['diagnostics', 'desktop-health'])!
	assert command.program == '/usr/bin/vinix-session'
	assert command.argv([], false) == ['--desktop-health']
	challenge := 'a'.repeat(64)
	receipt := find(['diagnostics', 'desktop-health-receipt', challenge])!
	assert receipt.program == command.program
	assert receipt.argv([challenge], false) == ['--desktop-health-receipt', challenge]
}

fn test_network_inventory_runs_with_the_callers_credentials() ! {
	for verb in ['interfaces', 'routes'] {
		command := find(['network', verb])!
		assert command.program == '/usr/sbin/vinix-system'
		assert command.argv([], false) == [verb]
	}
	traffic := find(['network', 'status-json'])!
	assert traffic.program == '/usr/sbin/vinix-system'
	assert traffic.argv([], false) == ['network-status-json']
	assert traffic.argv([], true) == ['network-status-json']
	delta := find(['network', 'traffic-delta-json', '1'])!
	assert delta.program == traffic.program && !delta.approves
	assert delta.argv(['1'], false) == ['network-traffic-delta-json', '1']
	assert delta.argv(['1'], true) == ['network-traffic-delta-json', '1']
	selected := find(['network', 'interface-traffic-delta-json', 'eth0', '1'])!
	assert !selected.approves && selected.program == '/usr/sbin/vinix-system'
	assert selected.argv(['eth0', '1'], false) == ['network-interface-traffic-delta-json', 'eth0', '1']
	snapshot := find(['network', 'snapshot-json'])!
	assert snapshot.program == '/usr/sbin/vinix-system'
	assert snapshot.argv([], false) == ['network-snapshot-json']
	assert snapshot.argv([], true) == ['network-snapshot-json']
	summary := find(['network', 'export-summary'])!
	assert summary.program == snapshot.program && !summary.approves
	assert summary.argv([], false) == ['network-export-summary']
	assert summary.argv([], true) == ['network-export-summary']
	listeners := find(['network', 'export-tcp-listeners'])!
	assert listeners.program == '/usr/sbin/vinix-system' && !listeners.approves
	assert listeners.argv([], false) == ['network-export-tcp-listeners']
	assert listeners.argv([], true) == ['network-export-tcp-listeners']
	detailed_listeners := find(['network', 'tcp-listeners-json'])!
	assert detailed_listeners.program == listeners.program && !detailed_listeners.approves
	assert detailed_listeners.argv([], false) == ['network-tcp-listeners-json']
	assert detailed_listeners.argv([], true) == ['network-tcp-listeners-json']
	one_snapshot := find(['network', 'interface-snapshot-json', 'eth0'])!
	assert one_snapshot.program == snapshot.program && !one_snapshot.approves
	assert one_snapshot.argv(['eth0'], false) == ['network-interface-snapshot-json', 'eth0']
	assert one_snapshot.argv(['eth0'], true) == ['network-interface-snapshot-json', 'eth0']
}

fn test_managed_dns_json_reports_run_with_the_callers_credentials() ! {
	for verb, action in {'dns-json': 'status-json', 'dns-review-dhcp-json': 'review-dhcp-json'} {
		command := find(['network', verb])!
		assert command.program == '/usr/sbin/vinix-system'
		assert command.argv([], false) == ['dns', action]
		assert command.argv([], true) == ['dns', action]
	}
	servers := ['127.0.0.1,::1']
	review := find(['network', 'dns-review-static-json', ...servers])!
	assert review.program == '/usr/sbin/vinix-system'
	assert review.argv(servers, false) == ['dns', 'review-static-json', ...servers]
	assert review.argv(servers, true) == ['dns', 'review-static-json', ...servers]
}

fn test_managed_hosts_json_reports_run_with_the_callers_credentials() ! {
	for verb, spec in {
		'hosts-json': ['list-json']
		'hosts-review-set-json': ['review-set-json', 'example.test', '192.0.2.1']
		'hosts-review-remove-json': ['review-remove-json', 'example.test']
	} {
		command := find(['network', verb, ...spec[1..]])!
		assert command.program == '/usr/sbin/vinix-system'
		assert command.argv(spec[1..], false) == ['hosts', ...spec]
		assert command.argv(spec[1..], true) == ['hosts', ...spec]
	}
}

fn test_live_ipv4_json_reads_use_the_callers_credentials() ! {
	status := find(['network', 'ipv4-profile-json'])!
	assert status.program == '/usr/sbin/vinix-system'
	assert status.argv([], false) == ['ipv4', 'profile-json']
	assert status.argv([], true) == ['ipv4', 'profile-json']
	profile := ['192.0.2.43/25,192.0.2.1']
	review := find(['network', 'ipv4-profile-review-json', ...profile])!
	assert review.program == status.program
	assert review.argv(profile, false) == ['ipv4', 'profile-review-json', ...profile]
	assert review.argv(profile, true) == ['ipv4', 'profile-review-json', ...profile]
}

fn test_network_trial_finish_uses_named_administrator_actions() ! {
	fingerprint := 'a'.repeat(64)
	for operation in ['confirm', 'cancel'] {
		verb := 'ipv4-profile-${operation}'
		command := find(['network', verb, fingerprint])!
		assert command.program == auth
		assert command.argv([fingerprint], false) == ['run', 'network-${verb}', fingerprint]
		assert command.argv([fingerprint], true) == ['run', 'network-${verb}', fingerprint]
	}
	for verb in ['ipv4-profile-trial-status', 'ipv4-profile-trial-status-json'] {
		status := find(['network', verb])!
		assert status.program == auth
		assert status.argv([], false) == ['run', 'network-' + verb]
		assert status.argv([], true) == ['run', 'network-' + verb]
	}
}

fn test_service_lifecycle_uses_named_own_account_authentication_actions() ! {
	for verb in ['start', 'stop', 'restart', 'enable', 'disable'] {
		command := find(['services', verb, 'example.service'])!
		assert command.program == auth
		assert command.argv(['example.service'], false) == ['run', 'session-service-${verb}', 'example.service']
	}
}

fn test_service_logs_runs_in_the_callers_session() ! {
	command := find(['services', 'logs', 'clock-sync', '20'])!
	assert command.program == '/usr/bin/vinix-session'
	assert command.argv(['clock-sync', '20'], false) == ['--service-logs', 'clock-sync', '20']
}

fn test_service_status_json_runs_in_the_callers_session() ! {
	command := find(['services', 'status-json'])!
	assert command.program == '/usr/bin/vinix-session'
	assert command.argv([], false) == ['--service-status-json']
	assert command.argv([], true) == ['--service-status-json']
}
