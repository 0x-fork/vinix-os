// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import authclient
import authproto
import desktop.diagnosticlog
import json2
import net
import os

const hosts_journal = '/var/log/vinix-diagnostics/events.jsonl'

fn hosts_fingerprint(reply string) string {
	for line in reply.split_into_lines() {
		if line.starts_with('fingerprint\t') { return line['fingerprint\t'.len..] }
	}
	return ''
}

struct HostsReviewFixture {
	version     int
	host        string
	old_address ?string @[json_null]
	new_address ?string @[json_null]
	fingerprint string
}

fn hosts_json_review(result Ran, host string, before ?string, after ?string) !string {
	if result.status != 0 { return error('JSON hosts review failed: ${result.output}') }
	review := json2.decode[HostsReviewFixture](result.output)!
	if review.version != 1 || review.host != host || review.old_address != before
		|| review.new_address != after || review.fingerprint.len != 64
		|| result.output != json2.encode(review) + '\n' {
		return error('unexpected JSON hosts review: ${result.output}')
	}
	return review.fingerprint
}

fn managed_hosts_wire_denial(args []string) int {
	mut fields := [args[0].bytes(), []u8{}, []u8{}]
	fields << args[1..].map(it.bytes())
	mut response := authclient.ask_root(authclient.default_socket, authproto.op_run, ...fields) or {
		return 1
	}
	defer { response.close() }
	return if response.code == authproto.status_denied { 0 } else { 2 }
}

fn require_managed_hosts_outcomes(expected []diagnosticlog.Kind) ! {
	lines := read_text(hosts_journal).split_into_lines().filter(it.contains('"component":"hosts-mapping"'))
	if lines.len != expected.len { return error('unexpected managed hosts event count: ${lines.len}') }
	for index, line in lines {
		event := json2.decode[diagnosticlog.Event](line)!
		if event.kind != expected[index] || event.version != 1 || event.component != 'hosts-mapping'
			|| event.pid != 0 || event.value != 0 || diagnosticlog.json_line(event) != line {
			return error('invalid managed hosts event fields: ${line}')
		}
	}
}

fn require_managed_hosts_export() ! {
	journal := diagnosticlog.system()!
	summary := journal.summary(component: 'hosts-mapping')!
	expected := '{"version":1,"events":[{"kind":"hosts_set_applied","count":1},{"kind":"hosts_set_apply_failed","count":1},{"kind":"hosts_remove_applied","count":1},{"kind":"hosts_remove_apply_failed","count":1}]}'
	if json2.encode(summary) != expected { return error('managed hosts export did not contain just the expected counts') }
}

fn scenario_managed_hosts(mut t Test) {
	verify_managed_hosts(mut t) or { t.check(false, err.msg()) }
}

fn verify_managed_hosts(mut t Test) ! {
	db := t.make_accounts()
	alex := must_user(db, 'alex')
	sam := must_user(db, 'sam')
	t.start_authd()
	baseline := '127.0.0.1 localhost\n# this remains locally managed\n192.0.2.8 local.example\n'
	os.write_file('/etc/hosts', baseline) or {
		t.check(false, '${err}')
		return
	}
	os.chmod('/etc/hosts', 0o644) or {
		t.check(false, '${err}')
		return
	}
	host := 'managed-build.example'
	address := '192.0.2.12'
	tool := ['/usr/sbin/vinix-system', 'hosts']
	admin := ['/usr/bin/vinix-admin', 'network']
	empty := '{"version":1,"entries":[]}\n'
	before := run([...admin, 'hosts-json'], '', db, sam)
	root_before := run([...tool, 'list-json'], '', none, none)
	if !t.check(before.status == 0 && before.output == empty && root_before.status == 0
		&& root_before.output == empty, 'JSON inventory omits local aliases and unmanaged lines') {
		return
	}
	os.chmod('/etc/hosts', 0o600)!
	private := run([...admin, 'hosts-json'], '', db, sam)
	os.chmod('/etc/hosts', 0o644)!
	wrong_path := run([...admin, 'hosts-json', '/etc/passwd'], '', db, sam)
	bad_host := run([...admin, 'hosts-review-set-json', 'localhost', address], '', db, sam)
	t.check(private.status == 1 && !private.output.contains('local.example') && !private.output.contains('"entries":')
		&& wrong_path.status == 2 && !wrong_path.output.contains('"entries":')
		&& bad_host.status == 1 && !bad_host.output.contains('"fingerprint":'), 'JSON inventory and reviews enforce file access, fixed paths and reserved names')
	dual := run([...admin, 'hosts-review-set-json', 'IPv6.TEST', '2001:0DB8:0:0::4'], '', db, sam)
	hosts_json_review(dual, 'ipv6.test', none, '2001:db8::4')!
	initial := run([...tool, 'review-set', host, address], '', db, sam)
	initial_json := run([...admin, 'hosts-review-set-json', host.to_upper(), address], '', db, sam)
	fingerprint := hosts_json_review(initial_json, host, none, address)!
	if !t.check(initial.status == 0 && hosts_fingerprint(initial.output) == fingerprint,
		'ordinary account gets the same set fingerprint from text and JSON reviews') {
		return
	}
	apply := [...admin, 'hosts-apply-set', fingerprint, host, address]
	denied := run(apply, sam_password + '\n', db, sam)
	t.check(denied.status != 0 && read_text('/etc/hosts') == baseline, 'ordinary account cannot apply')
	wire_denied := run(['/sbin/init', 'managed-hosts-wire-denial', 'network-hosts-set', fingerprint,
		host, address], '', db, sam)
	t.check(wire_denied.status == 0 && read_text('/etc/hosts') == baseline,
		'the authorization service refuses an ordinary hosts set request on its socket')
	direct := run([...tool, 'apply-set', fingerprint, host, address], '', db, alex)
	t.check(direct.status != 0 && read_text('/etc/hosts') == baseline, 'administrator must use authorization service')
	root_set := run([...tool, 'apply-set', fingerprint, host, address], '', none, none)
	root_preview := run([...tool, 'review-remove-json', host], '', none, none)
	root_fingerprint := hosts_json_review(root_preview, host, address, none)!
	root_remove := run([...tool, 'apply-remove', root_fingerprint, host], '', none, none)
	t.check(root_set.status == 0 && root_remove.status == 0 && read_text('/etc/hosts') == baseline,
		'direct root set and remove preserve the local lines')
	require_managed_hosts_outcomes([])!
	changed_baseline := baseline + '# changed since the review\n'
	os.write_file('/etc/hosts', changed_baseline) or {
		t.check(false, '${err}')
		return
	}
	stale := run(apply, alex_password + '\n', db, alex)
	t.check(stale.status != 0 && read_text('/etc/hosts') == changed_baseline, 'stale review cannot overwrite new data')
	fresh := run([...admin, 'hosts-review-set-json', host, address], '', db, alex)
	fresh_fingerprint := hosts_json_review(fresh, host, none, address)!
	incoming := [...admin, 'hosts-apply-set', fresh_fingerprint, host, address]
	accepted := run(incoming, alex_password + '\n', db, alex)
	if !t.check(accepted.status == 0, 'administrator can apply a fresh review: ${accepted.output}') {
		return
	}
	resolved := net.lookup_host(host) or { []string{} }
	t.check(address in resolved, 'managed host is resolved by libc: ${resolved}')
	status := run([...tool, 'list'], '', db, sam)
	t.check(status.status == 0 && status.output.contains('host\t${host}\t${address}'), 'ordinary account can inspect effective mapping')
	status_json := run([...admin, 'hosts-json'], '', db, sam)
	t.check(status_json.status == 0 && status_json.output == '{"version":1,"entries":[{"host":"${host}","address":"${address}"}]}\n',
		'ordinary JSON inventory lists the managed mapping')
	preview := run([...tool, 'review-remove', host], '', db, sam)
	preview_json := run([...admin, 'hosts-review-remove-json', host], '', db, sam)
	remove_fingerprint := hosts_json_review(preview_json, host, address, none)!
	t.check(preview.status == 0 && hosts_fingerprint(preview.output) == remove_fingerprint,
		'ordinary account gets the same removal fingerprint from text and JSON reviews')
	before_remove := read_text('/etc/hosts')
	remove_denied := run(['/sbin/init', 'managed-hosts-wire-denial', 'network-hosts-remove',
		remove_fingerprint, host], '', db, sam)
	t.check(remove_denied.status == 0 && read_text('/etc/hosts') == before_remove,
		'the authorization service refuses an ordinary hosts remove request on its socket')
	require_managed_hosts_outcomes([.hosts_set_apply_failed, .hosts_set_applied])!
	wrong_remove := run([...admin, 'hosts-apply-remove', '0'.repeat(64), host], alex_password + '\n', db, alex)
	t.check(wrong_remove.status != 0 && read_text('/etc/hosts') == before_remove,
		'wrong removal fingerprint preserves the managed mapping')
	removed := run([...admin, 'hosts-apply-remove', remove_fingerprint, host], alex_password + '\n', db, alex)
	t.check(removed.status == 0 && read_text('/etc/hosts') == changed_baseline, 'removing managed mapping preserves rest of hosts file')
	final := run([...admin, 'hosts-json'], '', db, sam)
	t.check(final.status == 0 && final.output == empty, 'JSON inventory is empty after managed removal')
	help := run(['/usr/bin/vinix-admin', 'help', 'network'], '', db, sam)
	t.check(help.status == 0 && help.output.contains('  network hosts-json\n')
		&& help.output.contains('  network hosts-review-set-json HOST ADDRESS\n')
		&& help.output.contains('  network hosts-review-remove-json HOST\n'), 'administrator help lists the managed hosts JSON commands')
	log := read_text('/var/log/vinix/auth.log')
	t.check(log.contains('uid=${alex.uid} run network-hosts-set as alex: exit 0')
		&& log.contains('uid=${alex.uid} run network-hosts-set as alex: exit 1')
		&& log.contains('uid=${alex.uid} run network-hosts-remove as alex: exit 0')
		&& log.contains('uid=${alex.uid} run network-hosts-remove as alex: exit 1')
		&& log.contains('uid=${sam.uid} run network-hosts-set: denied')
		&& log.contains('uid=${sam.uid} run network-hosts-remove: denied'), 'audit names the actor and both hosts action outcomes')
	require_managed_hosts_outcomes([.hosts_set_apply_failed, .hosts_set_applied,
		.hosts_remove_apply_failed, .hosts_remove_applied])!
	require_managed_hosts_export()!
	private_journal := run(['/sbin/init', 'probe', 'read', hosts_journal], '', db, sam)
	t.check(mode_of(hosts_journal) == 0o600 && owner_of(hosts_journal) == 0 && private_journal.status != 0,
		'ordinary account cannot read the private hosts events')
	t.info('Managed hosts authorization journal records one private outcome per authorized apply and exports fixed counts')
	t.info('Managed hosts JSON preserved permissions, canonical mappings and review fingerprints')
}
