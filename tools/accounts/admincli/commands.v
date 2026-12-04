// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module admincli

pub const auth = '/usr/bin/vinix-auth'
pub const packages = '/usr/bin/vinix-package'

pub struct Command {
pub:
	group      string
	verb       string
	parameters []string
	program    string
	arguments  []string
	approves   bool
}

pub const commands = [
	Command{'services', 'list', [], '/usr/bin/vinix-session', ['--session-control', 'services'], false},
	Command{'services', 'status', [], '/usr/bin/vinix-session', ['--session-control', 'service.status'], false},
	Command{'services', 'status-json', [], '/usr/bin/vinix-session', ['--service-status-json'], false},
	Command{'services', 'status-detail-json', [], '/usr/bin/vinix-session', ['--service-status-detail-json'], false},
	Command{'services', 'wait-json', ['NAME', 'STATE', 'SECONDS'], '/usr/bin/vinix-session', ['--service-wait-json'], false},
	Command{'services', 'dependencies-json', ['NAME'], '/usr/bin/vinix-session', ['--service-dependencies-json'], false},
	Command{'services', 'logs', ['NAME', 'LINES'], '/usr/bin/vinix-session', ['--service-logs'], false},
	Command{'services', 'logs-json', ['NAME', 'LINES'], '/usr/bin/vinix-session', ['--service-logs-json'], false},
	Command{'services', 'export-log-counts', ['NAME', 'LINES'], '/usr/bin/vinix-session', ['--service-export-log-counts'], false},
	Command{'services', 'start', ['NAME'], auth, ['run', 'session-service-start'], false},
	Command{'services', 'stop', ['NAME'], auth, ['run', 'session-service-stop'], false},
	Command{'services', 'restart', ['NAME'], auth, ['run', 'session-service-restart'], false},
	Command{'services', 'enable', ['NAME'], auth, ['run', 'session-service-enable'], false},
	Command{'services', 'disable', ['NAME'], auth, ['run', 'session-service-disable'], false},
	Command{'services', 'ssh-status', [], auth, ['run', 'system-ssh-status'], false},
	Command{'services', 'ssh-status-json', [], auth, ['run', 'system-ssh-status-json'], false},
	Command{'services', 'ssh-check', [], auth, ['run', 'system-ssh-check'], false},
	Command{'services', 'ssh-start', [], auth, ['run', 'system-ssh-start'], false},
	Command{'services', 'ssh-stop', [], auth, ['run', 'system-ssh-stop'], false},
	Command{'services', 'ssh-reload', [], auth, ['run', 'system-ssh-reload'], false},
	Command{'services', 'ssh-enable', [], auth, ['run', 'system-ssh-enable'], false},
	Command{'services', 'ssh-disable', [], auth, ['run', 'system-ssh-disable'], false},
	Command{'services', 'audit-status', [], auth, ['run', 'system-audit-status'], false},
	Command{'services', 'audit-status-json', [], auth, ['run', 'system-audit-status-json'], false},
	Command{'services', 'audit-retention-json', [], auth, ['run', 'system-audit-retention-json'], false},
	Command{'services', 'audit-flush', [], auth, ['run', 'system-audit-flush'], false},
	Command{'services', 'audit-flush-json', [], auth, ['run', 'system-audit-flush-json'], false},
	Command{'users', 'list', [], auth, ['run', 'account-list'], false},
	Command{'users', 'list-json', [], auth, ['run', 'account-list-json', '0'], false},
	Command{'users', 'list-json-after', ['UID'], auth, ['run', 'account-list-json'], false},
	Command{'users', 'check', [], auth, ['run', 'account-check'], false},
	Command{'users', 'ssh-inventory', ['SHA256:FINGERPRINT'], auth, ['run', 'account-ssh-inventory'], false},
	Command{'users', 'add', ['NAME', 'FULL-NAME', 'admin|standard'], auth, ['run', '--input',
		'account-add'], false},
	Command{'users', 'remove', ['NAME'], auth, ['run', 'account-remove'], false},
	Command{'users', 'password', ['NAME'], auth, ['run', '--input', 'account-password'], false},
	Command{'users', 'lock', ['NAME', 'on|off'], auth, ['run', 'account-lock'], false},
	Command{'users', 'rename', ['NAME', 'FULL-NAME'], auth, ['run', 'account-rename'], false},
	Command{'users', 'admin', ['NAME', 'on|off'], auth, ['run', 'account-admin'], false},
	Command{'storage', 'mounts', [], '', ['/proc/mounts'], false},
	Command{'storage', 'mounts-json', [], '/usr/sbin/vinix-system', ['mounts-json'], false},
	Command{'storage', 'mounts-capacity-json', [], '/usr/sbin/vinix-system', ['mounts-capacity-json'], false},
	Command{'storage', 'capacity-json', ['PATH'], '/usr/sbin/vinix-system', ['filesystem-capacity-json'], false},
	Command{'storage', 'capacity-interval-json', ['PATH', 'SECONDS'], '/usr/sbin/vinix-system',
		['filesystem-capacity-interval-json'], false},
	Command{'storage', 'status', ['DEVICE'], '/usr/sbin/vinix-volume', ['status'], false},
	Command{'storage', 'status-json', ['DEVICE'], '/usr/sbin/vinix-volume', ['status-json'], false},
	Command{'storage', 'health', ['DEVICE'], '/usr/sbin/vinix-volume', ['health'], false},
	Command{'storage', 'health-json', ['DEVICE'], '/usr/sbin/vinix-volume', ['health-json'], false},
	Command{'storage', 'review-map', ['DEVICE', 'SLOT', 'OFFSET_BYTES', 'LENGTH_BYTES', 'ro|rw'],
		'/usr/sbin/vinix-volume', ['review-map'], false},
	Command{'storage', 'review-map-json', ['DEVICE', 'SLOT', 'OFFSET_BYTES', 'LENGTH_BYTES', 'ro|rw'],
		'/usr/sbin/vinix-volume', ['review-map-json'], false},
	Command{'storage', 'apply-map', ['DEVICE', 'SLOT', 'OFFSET_BYTES', 'LENGTH_BYTES', 'ro|rw', 'FINGERPRINT'],
		auth, ['run', 'storage-map-apply'], false},
	Command{'storage', 'review-grow', ['DEVICE', 'LENGTH_BYTES'], '/usr/sbin/vinix-volume',
		['review-grow'], false},
	Command{'storage', 'review-grow-json', ['DEVICE', 'LENGTH_BYTES'], '/usr/sbin/vinix-volume',
		['review-grow-json'], false},
	Command{'storage', 'apply-grow', ['DEVICE', 'LENGTH_BYTES', 'FINGERPRINT'], auth,
		['run', 'storage-grow-apply'], false},
	Command{'storage', 'review-remove', ['DEVICE'], '/usr/sbin/vinix-volume', ['review-remove'], false},
	Command{'storage', 'review-remove-json', ['DEVICE'], '/usr/sbin/vinix-volume',
		['review-remove-json'], false},
	Command{'storage', 'apply-remove', ['DEVICE', 'FINGERPRINT'], auth, ['run', 'storage-remove-apply'], false},
	Command{'network', 'status', [], '', ['/proc/net/dev'], false},
	Command{'network', 'status-json', [], '/usr/sbin/vinix-system', ['network-status-json'], false},
	Command{'network', 'traffic-delta-json', ['SECONDS'], '/usr/sbin/vinix-system', ['network-traffic-delta-json'], false},
	Command{'network', 'interface-traffic-delta-json', ['NAME', 'SECONDS'], '/usr/sbin/vinix-system',
		['network-interface-traffic-delta-json'], false},
	Command{'network', 'snapshot-json', [], '/usr/sbin/vinix-system', ['network-snapshot-json'], false},
	Command{'network', 'export-summary', [], '/usr/sbin/vinix-system', ['network-export-summary'], false},
	Command{'network', 'tcp-listeners-json', [], '/usr/sbin/vinix-system', ['network-tcp-listeners-json'], false},
	Command{'network', 'export-tcp-listeners', [], '/usr/sbin/vinix-system', ['network-export-tcp-listeners'], false},
	Command{'network', 'interface-snapshot-json', ['NAME'], '/usr/sbin/vinix-system',
		['network-interface-snapshot-json'], false},
	Command{'network', 'interfaces', [], '/usr/sbin/vinix-system', ['interfaces'], false},
	Command{'network', 'routes', [], '/usr/sbin/vinix-system', ['routes'], false},
	Command{'network', 'hostname', ['NAME'], auth, ['run', 'hostname-set'], false},
	Command{'network', 'ipv4-gateway', [], '/usr/sbin/vinix-system', ['ipv4', 'gateway'], false},
	Command{'network', 'ipv4-gateway-review', ['ADDRESS'], '/usr/sbin/vinix-system', ['ipv4', 'gateway-review'], false},
	Command{'network', 'ipv4-gateway-apply', ['FINGERPRINT', 'ADDRESS'], auth, ['run', 'network-ipv4-gateway'], false},
	Command{'network', 'ipv4-profile', [], '/usr/sbin/vinix-system', ['ipv4', 'profile'], false},
	Command{'network', 'ipv4-profile-json', [], '/usr/sbin/vinix-system', ['ipv4', 'profile-json'], false},
	Command{'network', 'ipv4-profile-review', ['ADDRESS/PREFIX,GATEWAY'], '/usr/sbin/vinix-system', ['ipv4', 'profile-review'], false},
	Command{'network', 'ipv4-profile-review-json', ['ADDRESS/PREFIX,GATEWAY'], '/usr/sbin/vinix-system', ['ipv4', 'profile-review-json'], false},
	Command{'network', 'ipv4-profile-apply', ['FINGERPRINT', 'ADDRESS/PREFIX,GATEWAY'], auth, ['run', 'network-ipv4-profile'], false},
	Command{'network', 'ipv4-profile-trial', ['FINGERPRINT', 'ADDRESS/PREFIX,GATEWAY', 'SECONDS'], auth, ['run', 'network-ipv4-profile-trial'], false},
	Command{'network', 'ipv4-profile-trial-status', [], auth, ['run', 'network-ipv4-profile-trial-status'], false},
	Command{'network', 'ipv4-profile-trial-status-json', [], auth, ['run', 'network-ipv4-profile-trial-status-json'], false},
	Command{'network', 'ipv4-profile-confirm', ['FINGERPRINT'], auth, ['run', 'network-ipv4-profile-confirm'], false},
	Command{'network', 'ipv4-profile-cancel', ['FINGERPRINT'], auth, ['run', 'network-ipv4-profile-cancel'], false},
	Command{'network', 'dns', [], '/usr/sbin/vinix-system', ['dns', 'status'], false},
	Command{'network', 'dns-json', [], '/usr/sbin/vinix-system', ['dns', 'status-json'], false},
	Command{'network', 'dns-review-static', ['SERVERS'], '/usr/sbin/vinix-system', ['dns', 'review-static'], false},
	Command{'network', 'dns-review-static-json', ['SERVERS'], '/usr/sbin/vinix-system', ['dns', 'review-static-json'], false},
	Command{'network', 'dns-apply-static', ['FINGERPRINT', 'SERVERS'], auth, ['run', 'network-dns-static'], false},
	Command{'network', 'dns-review-dhcp', [], '/usr/sbin/vinix-system', ['dns', 'review-dhcp'], false},
	Command{'network', 'dns-review-dhcp-json', [], '/usr/sbin/vinix-system', ['dns', 'review-dhcp-json'], false},
	Command{'network', 'dns-apply-dhcp', ['FINGERPRINT'], auth, ['run', 'network-dns-dhcp'], false},
	Command{'network', 'hosts', [], '/usr/sbin/vinix-system', ['hosts', 'list'], false},
	Command{'network', 'hosts-json', [], '/usr/sbin/vinix-system', ['hosts', 'list-json'], false},
	Command{'network', 'hosts-review-set', ['HOST', 'ADDRESS'], '/usr/sbin/vinix-system', ['hosts',
		'review-set'], false},
	Command{'network', 'hosts-review-set-json', ['HOST', 'ADDRESS'], '/usr/sbin/vinix-system', ['hosts',
		'review-set-json'], false},
	Command{'network', 'hosts-review-remove', ['HOST'], '/usr/sbin/vinix-system', ['hosts',
		'review-remove'], false},
	Command{'network', 'hosts-review-remove-json', ['HOST'], '/usr/sbin/vinix-system', ['hosts',
		'review-remove-json'], false},
	Command{'network', 'hosts-apply-set', ['FINGERPRINT', 'HOST', 'ADDRESS'], auth, ['run',
		'network-hosts-set'], false},
	Command{'network', 'hosts-apply-remove', ['FINGERPRINT', 'HOST'], auth, ['run',
		'network-hosts-remove'], false},
	Command{'updates', 'status', [], '', [], false},
	Command{'updates', 'status-json', [], '', [], false},
	Command{'updates', 'trial-receipt', ['CHALLENGE'], '', [], false},
	Command{'updates', 'installed-receipt', ['CHALLENGE'], '', [], false},
	Command{'updates', 'installed-ready', ['CHALLENGE'], '', [], false},
	Command{'updates', 'list', [], packages, ['--json', 'updates'], false},
	Command{'updates', 'review-upgrade', [], packages, ['--json', 'review', 'upgrade'], false},
	Command{'updates', 'apply-upgrade', ['FINGERPRINT'], packages, ['apply'], true},
	Command{'policy', 'show', [], packages, ['policy'], false},
	Command{'policy', 'review', ['FILE'], packages, ['policy-review'], false},
	Command{'policy', 'apply', ['FINGERPRINT', 'FILE'], packages, ['policy-apply'], true},
	Command{'diagnostics', 'show', [], '/usr/bin/vinix-diagnostics', ['show'], false},
	Command{'diagnostics', 'tail', ['N'], '/usr/bin/vinix-diagnostics', ['tail'], false},
	Command{'diagnostics', 'boots', [], '/usr/bin/vinix-diagnostics', ['boots'], false},
	Command{'diagnostics', 'retention', [], '/usr/bin/vinix-diagnostics', ['retention'], false},
	Command{'diagnostics', 'memory-json', [], '/usr/bin/vinix-diagnostics', ['memory-json'], false},
	Command{'diagnostics', 'cpu-json', ['SECONDS'], '/usr/bin/vinix-diagnostics', ['cpu-json'], false},
	Command{'diagnostics', 'system-io-json', ['SECONDS'], '/usr/bin/vinix-diagnostics', ['system-io-json'], false},
	Command{'diagnostics', 'boot-status', [], '/usr/bin/vinix-diagnostics', ['boot-status'], false},
	Command{'diagnostics', 'compare-boot-status', [], '/usr/bin/vinix-diagnostics', ['compare-boot-status'], false},
	Command{'diagnostics', 'boot-status-history', ['N'], '/usr/bin/vinix-diagnostics', ['boot-status-history'], false},
	Command{'diagnostics', 'export-boot-status', ['N'], '/usr/bin/vinix-diagnostics', ['export-boot-status'], false},
	Command{'diagnostics', 'compare-boots', ['BEFORE_UUID', 'AFTER_UUID'], '/usr/bin/vinix-diagnostics',
		['compare-boots'], false},
	Command{'diagnostics', 'compare-timelines', ['BEFORE_UUID', 'AFTER_UUID', 'BUCKET_MS', 'BUCKET_COUNT'],
		'/usr/bin/vinix-diagnostics', ['compare-timelines'], false},
	Command{'diagnostics', 'export', [], '/usr/bin/vinix-diagnostics', ['export'], false},
	Command{'diagnostics', 'export-last', ['N'], '/usr/bin/vinix-diagnostics', ['export', '--last'], false},
	Command{'diagnostics', 'export-timeline', ['BUCKET_MS', 'BUCKET_COUNT'], '/usr/bin/vinix-diagnostics',
		['export-timeline'], false},
	Command{'diagnostics', 'export-auth-audit', [], auth, ['run', 'auth-audit-export'], false},
	Command{'diagnostics', 'follow', ['SECONDS'], '/usr/bin/vinix-diagnostics', ['follow'], false},
	Command{'diagnostics', 'desktop-health', [], '/usr/bin/vinix-session', ['--desktop-health'], false},
	Command{'diagnostics', 'desktop-health-receipt', ['CHALLENGE'], '/usr/bin/vinix-session', [
		'--desktop-health-receipt'], false},
	Command{'diagnostics', 'inspect', ['PID'], '/usr/bin/vinix-diagnostics', ['inspect'], false},
	Command{'diagnostics', 'process-threads-json', ['PID'], '/usr/bin/vinix-diagnostics', ['process-threads-json'], false},
	Command{'diagnostics', 'process-cpu-json', ['PID'], '/usr/bin/vinix-diagnostics', ['process-cpu-json'], false},
	Command{'diagnostics', 'process-cpu-delta-json', ['PID', 'SECONDS'], '/usr/bin/vinix-diagnostics', ['process-cpu-delta-json'], false},
	Command{'diagnostics', 'process-resident-json', ['PID'], '/usr/bin/vinix-diagnostics', ['process-resident-json'], false},
	Command{'diagnostics', 'process-resident-delta-json', ['PID', 'SECONDS'], '/usr/bin/vinix-diagnostics',
		['process-resident-delta-json'], false},
	Command{'diagnostics', 'process-page-faults-json', ['PID'], '/usr/bin/vinix-diagnostics', [
		'process-page-faults-json'], false},
	Command{'diagnostics', 'process-page-faults-delta-json', ['PID', 'SECONDS'], '/usr/bin/vinix-diagnostics', [
		'process-page-faults-delta-json'], false},
	Command{'diagnostics', 'process-io-json', ['PID'], '/usr/bin/vinix-diagnostics', ['process-io-json'], false},
	Command{'diagnostics', 'process-group-json', ['PID'], '/usr/bin/vinix-diagnostics', ['process-group-json'], false},
	Command{'diagnostics', 'process-group-placement-json', ['PID'], '/usr/bin/vinix-diagnostics',
		['process-group-placement-json'], false},
	Command{'diagnostics', 'process-group-memory-json', ['PID'], '/usr/bin/vinix-diagnostics',
		['process-group-memory-json'], false},
	Command{'diagnostics', 'process-group-topology-json', ['PID'], '/usr/bin/vinix-diagnostics',
		['process-group-topology-json'], false},
	Command{'diagnostics', 'process-group-io-limits-json', ['PID'], '/usr/bin/vinix-diagnostics',
		['process-group-io-limits-json'], false},
	Command{'diagnostics', 'process-group-delta-json', ['PID', 'SECONDS'], '/usr/bin/vinix-diagnostics', [
		'process-group-delta-json'], false},
	Command{'diagnostics', 'wait-process-group-pressure', ['PID', 'SECONDS'], '/usr/bin/vinix-diagnostics',
		['wait-process-group-pressure'], false},
	Command{'diagnostics', 'observe-process-group-pressure', ['PID', 'SECONDS', 'MAX_UPDATES'],
		'/usr/bin/vinix-diagnostics', ['observe-process-group-pressure'], false},
	Command{'diagnostics', 'observe-process-group-pressure-for', ['PID', 'SECONDS', 'MAX_UPDATES',
		'memory|swap|cpu|io|tasks'], '/usr/bin/vinix-diagnostics', ['observe-process-group-pressure-for'], false},
	Command{'diagnostics', 'export-process-group-pressure', ['PID', 'SECONDS', 'MAX_UPDATES'],
		'/usr/bin/vinix-diagnostics', ['export-process-group-pressure'], false},
	Command{'diagnostics', 'process-exits-json', [], '/usr/bin/vinix-diagnostics', ['process-exits-json'], false},
	Command{'diagnostics', 'export-process-exits', [], '/usr/bin/vinix-diagnostics', ['export-process-exits'], false},
	Command{'diagnostics', 'process-io-delta-json', ['PID', 'SECONDS'], '/usr/bin/vinix-diagnostics', [
		'process-io-delta-json'], false},
	Command{'diagnostics', 'observe', ['PID', 'SECONDS'], '/usr/bin/vinix-diagnostics', ['observe'], false},
	Command{'diagnostics', 'observe-summary', ['PID', 'SECONDS'], '/usr/bin/vinix-diagnostics', [
		'observe-summary'], false},
	Command{'diagnostics', 'observe-threads-summary', ['PID', 'SECONDS'], '/usr/bin/vinix-diagnostics', [
		'observe-threads-summary'], false},
	Command{'diagnostics', 'stack', ['PID'], '/usr/bin/vinix-diagnostics', ['stack'], false},
	Command{'diagnostics', 'failures', [], '/usr/bin/vinix-diagnostics', ['failures'], false},
	Command{'diagnostics', 'export-failures', [], '/usr/bin/vinix-diagnostics', ['export-failures'], false},
	Command{'diagnostics', 'crashes', [], '/usr/bin/vinix-diagnostics', ['crashes'], false},
	Command{'diagnostics', 'export-crashes', [], '/usr/bin/vinix-diagnostics', ['export-crashes'], false},
]

pub fn (command Command) usage() string {
	return ([command.group, command.verb, ...command.parameters]).join(' ')
}

pub fn find(args []string) !Command {
	if args.len >= 2 {
		for command in commands {
			if args[0] != command.group || args[1] != command.verb { continue }
			if args.len != command.parameters.len + 2 {
				return error('usage: vinix-admin ' + command.usage())
			}
			// The direct diagnostics command also accepts a shorter automatic
			// boot selector. The wrapper requires the explicit pair so an option
			// cannot fill the now-vacant positional argument.
			if command.group == 'diagnostics' && command.verb in ['compare-boots', 'compare-timelines']
				&& args[2].starts_with('-') {
				return error('usage: vinix-admin ' + command.usage())
			}
			return command
		}
	}
	return error('unknown command. Run vinix-admin help.')
}

pub fn (command Command) argv(tail []string, root bool) []string {
	mut result := []string{}
	if command.approves && !root { result << 'admin' }
	result << command.arguments
	result << tail
	if command.group == 'updates' && command.verb == 'apply-upgrade' { result << 'upgrade' }
	return result
}
