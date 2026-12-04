// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import authclient
import authproto
import desktop.diagnosticlog
import json2
import net
import os
import time

#include <resolv.h>

fn C.res_query(&char, int, int, &u8, int) int

const test_active_resolver = '/etc/resolv.conf'
const test_dhcp_resolver = '/etc/.vinix-dhcp-resolv.conf'
const dns_journal = '/var/log/vinix-diagnostics/events.jsonl'
const static_boot_resolver = '# Vinix static resolver v1\nnameserver 192.0.2.53\noptions attempts:2 timeout:2\n'

struct DnsProfileFixture {
	mode        string   @[required]
	nameservers []string @[required]
}

struct DnsReviewFixture {
	version     int               @[required]
	before      DnsProfileFixture @[required]
	after       DnsProfileFixture @[required]
	fingerprint string            @[required]
}

fn dns_json_status(mode string, nameservers []string) string {
	profile := json2.encode(DnsProfileFixture{mode, nameservers})
	return '{"version":1,"profile":${profile}}\n'
}

fn dns_json_review(result Ran, before DnsProfileFixture, after DnsProfileFixture) !string {
	if result.status != 0 { return error('JSON DNS review failed: ${result.output}') }
	review := json2.decode[DnsReviewFixture](result.output)!
	if review.version != 1 || review.before != before || review.after != after
		|| review.fingerprint.len != 64 || result.output != json2.encode(review) + '\n' {
		return error('unexpected JSON DNS review: ${result.output}')
	}
	return review.fingerprint
}

fn managed_dns_wire_denial(fingerprint string) int {
	mut response := authclient.ask_root(authclient.default_socket, authproto.op_run,
		'network-dns-static'.bytes(), []u8{}, []u8{}, fingerprint.bytes(), '127.0.0.1'.bytes()) or { return 1 }
	defer { response.close() }
	return if response.code == authproto.status_denied { 0 } else { 2 }
}

fn managed_dns_lookup(mode string) int {
	// Both checks read the standard resolver file without a general
	// filesystem promise. The wire lookup also needs inet for musl's bind.
	pledge_number := $if arm64 { i64(248) } $else { i64(501) }
	promises := if mode == 'query' { c'stdio inet dns error' } else { c'stdio dns error' }
	if C.syscall(pledge_number, voidptr(promises), voidptr(0)) != 0 { return 89 }
	if !read_text(test_active_resolver).contains('nameserver 127.0.0.1\n') { return 88 }
	if mode == 'file' { return 0 }
	mut response := [512]u8{}
	length := C.res_query(c'managed-dns.vinix.invalid', 1, 1, &response[0], response.len)
	if length < 16 || length > response.len {
		eprintln('libc DNS query failed: ${length}')
		return 87
	}
	if response[length - 4] != 192 || response[length - 3] != 0
		|| response[length - 2] != 2 || response[length - 1] != 70 {
		return 86
	}
	println('192.0.2.70')
	return 0
}

fn answer_fixture_dns(mut resolver net.UdpConn) {
	resolver.set_read_timeout(10 * time.second)
	mut buffer := []u8{len: 512}
	for _ in 0 .. 4 {
		count, peer := resolver.read(mut buffer) or { break }
		if count < 17 || buffer[4] != 0 || buffer[5] != 1 { continue }
		mut end := 12
		for end < count && buffer[end] > 0 && buffer[end] <= 63 {
			end += int(buffer[end]) + 1
		}
		if end + 5 > count || buffer[end] != 0 { continue }
		is_address := buffer[end + 1] == 0 && buffer[end + 2] == 1
		mut reply := buffer[..end + 5].clone()
		reply[2] = 0x81
		reply[3] = 0x80
		for index in 6 .. 12 { reply[index] = 0 }
		if is_address {
			reply[7] = 1
			reply << [u8(0xc0), 12, 0, 1, 0, 1, 0, 0, 0, 1, 0, 4, 192, 0, 2, 70]
		}
		resolver.write_to(peer, reply) or { break }
	}
	resolver.close() or {}
}

fn require_managed_dns_outcomes(expected []diagnosticlog.Kind) ! {
	lines := read_text(dns_journal).split_into_lines().filter(it.contains('"component":"dns-profile"'))
	if lines.len != expected.len { return error('unexpected managed DNS event count: ${lines.len}') }
	for index, line in lines {
		event := json2.decode[diagnosticlog.Event](line)!
		if event.kind != expected[index] || event.version != 1 || event.component != 'dns-profile'
			|| event.pid != 0 || event.value != 0 || diagnosticlog.json_line(event) != line {
			return error('invalid managed DNS event fields: ${line}')
		}
	}
}

fn require_managed_dns_export() ! {
	journal := diagnosticlog.system()!
	summary := journal.summary(component: 'dns-profile')!
	expected := '{"version":1,"events":[{"kind":"dns_static_applied","count":1},{"kind":"dns_static_apply_failed","count":1},{"kind":"dns_dhcp_applied","count":1},{"kind":"dns_dhcp_apply_failed","count":1}]}'
	if json2.encode(summary) != expected { return error('managed DNS export did not contain just the expected counts') }
}

fn verify_managed_dns_profile(mut t Test) ! {
	// Supply a profile before the first writeback. Kernel publication must
	// create the automatic source while preserving these existing bytes.
	os.write_file(test_active_resolver, static_boot_resolver)!
	os.chmod(test_active_resolver, 0o644)!
	mut source := ''
	for _ in 0 .. 300 {
		source = read_text(test_dhcp_resolver)
		if source.starts_with('# Vinix DHCP resolver v1\nnameserver ') { break }
		time.sleep(100 * time.millisecond)
	}
	if !t.check(source.starts_with('# Vinix DHCP resolver v1\nnameserver ')
		&& read_text(test_active_resolver) == static_boot_resolver, 'DHCP publishes its source and preserves the active static profile') {
		return
	}
	db := t.make_accounts()
	alex := must_user(db, 'alex')
	sam := must_user(db, 'sam')
	t.start_authd()
	tool := ['/usr/bin/vinix-admin', 'network']
	before := DnsProfileFixture{'static', ['192.0.2.53']}
	static_json := run([...tool, 'dns-json'], '', db, sam)
	root_json := run(['/usr/sbin/vinix-system', 'dns', 'status-json'], '', none, none)
	if !t.check(static_json.status == 0 && static_json.output == dns_json_status(before.mode, before.nameservers)
		&& root_json.status == 0 && root_json.output == static_json.output, 'ordinary and root DNS status report the same active static profile') {
		return
	}
	dual_stack := run([...tool, 'dns-review-static-json', '127.0.0.1,0:0:0:0:0:0:0:1'], '', db, sam)
	dns_json_review(dual_stack, before, DnsProfileFixture{'static', ['127.0.0.1', '::1']})!
	bad_review := run([...tool, 'dns-review-static-json', 'resolver.invalid'], '', db, sam)
	bad_status := run([...tool, 'dns-json', test_dhcp_resolver], '', db, sam)
	if !t.check(bad_review.status == 1 && !bad_review.output.contains('"version":')
		&& bad_status.status == 2 && !bad_status.output.contains('"version":'), 'DNS JSON rejects invalid addresses and file overrides') {
		return
	}
	os.chmod(test_active_resolver, 0o600)!
	private_status := run([...tool, 'dns-json'], '', db, sam)
	os.chmod(test_active_resolver, 0o644)!
	t.check(private_status.status == 1 && !private_status.output.contains('"version":')
		&& !private_status.output.contains(before.nameservers[0]), 'ordinary JSON status respects active file permissions')
	initial := run([...tool, 'dns-review-static', '127.0.0.1'], '', db, sam)
	loopback := DnsProfileFixture{'static', ['127.0.0.1']}
	initial_json := run([...tool, 'dns-review-static-json', '127.0.0.1'], '', db, sam)
	fingerprint := dns_json_review(initial_json, before, loopback)!
	if !t.check(initial.status == 0 && hosts_fingerprint(initial.output) == fingerprint,
		'ordinary static DNS reviews use the same text and JSON fingerprint') {
		return
	}
	apply := [...tool, 'dns-apply-static', fingerprint, '127.0.0.1']
	denied := run(apply, sam_password + '\n', db, sam)
	t.check(denied.status != 0 && read_text(test_active_resolver) == static_boot_resolver, 'ordinary account cannot change DNS')
	wire_denied := run(['/sbin/init', 'managed-dns-wire-denial', fingerprint], '', db, sam)
	t.check(wire_denied.status == 0 && read_text(test_active_resolver) == static_boot_resolver,
		'the authorization service refuses an ordinary DNS apply request on its socket')
	direct := run(['/usr/sbin/vinix-system', 'dns', 'apply-static', fingerprint, '127.0.0.1'], '', db, alex)
	t.check(direct.status != 0 && read_text(test_active_resolver) == static_boot_resolver, 'administrator must use authorization service')
	changed := static_boot_resolver.replace('192.0.2.53', '192.0.2.54')
	os.write_file(test_active_resolver, changed)!
	root_direct := run(['/usr/sbin/vinix-system', 'dns', 'apply-static', fingerprint, '127.0.0.1'],
		'', none, none)
	t.check(root_direct.status != 0 && read_text(test_active_resolver) == changed,
		'direct root invocation also refuses the stale review')
	require_managed_dns_outcomes([])!
	stale := run(apply, alex_password + '\n', db, alex)
	t.check(stale.status != 0 && read_text(test_active_resolver) == changed, 'stale static review cannot replace new settings')
	fresh := run([...tool, 'dns-review-static-json', '127.0.0.1'], '', db, alex)
	fresh_fingerprint := dns_json_review(fresh, DnsProfileFixture{'static', ['192.0.2.54']}, loopback)!
	applied := run([...tool, 'dns-apply-static', fresh_fingerprint, '127.0.0.1'], alex_password + '\n', db, alex)
	if !t.check(applied.status == 0, 'authorized DNS profile apply: ${applied.output}') { return }
	mut resolver := net.listen_udp('127.0.0.1:53')!
	spawn answer_fixture_dns(mut resolver)
	file := run(['/sbin/init', 'managed-dns-lookup', 'file'], '', db, sam)
	t.check(file.status == 0, 'a DNS-only pledge can read the active resolver file')
	lookup := run(['/sbin/init', 'managed-dns-lookup', 'query'], '', db, sam)
	t.check(lookup.status == 0 && lookup.output.contains('192.0.2.70'), 'libc follows the selected nameserver under inet and dns pledges: ${lookup.output}')
	preview := run([...tool, 'dns-review-dhcp'], '', db, sam)
	preview_json := run([...tool, 'dns-review-dhcp-json'], '', db, sam)
	auto := DnsProfileFixture{'dhcp', source.split_into_lines().filter(it.starts_with('nameserver ')).map(it['nameserver '.len..])}
	dhcp_fingerprint := dns_json_review(preview_json, loopback, auto)!
	t.check(preview.status == 0 && hosts_fingerprint(preview.output) == dhcp_fingerprint, 'ordinary DHCP reviews share the same text and JSON fingerprint')
	before_restore := read_text(test_active_resolver)
	wrong_dhcp := run([...tool, 'dns-apply-dhcp', '0'.repeat(64)], alex_password + '\n', db, alex)
	t.check(wrong_dhcp.status != 0 && read_text(test_active_resolver) == before_restore,
		'wrong DHCP fingerprint preserves the active profile')
	restored := run([...tool, 'dns-apply-dhcp', dhcp_fingerprint], alex_password + '\n', db, alex)
	status := run([...tool, 'dns'], '', db, sam)
	dhcp_json := run([...tool, 'dns-json'], '', db, sam)
	t.check(restored.status == 0 && status.status == 0 && status.output.contains('mode\tdhcp')
		&& read_text(test_active_resolver) == source, 'return to the current DHCP resolvers: ${restored.output}')
	t.check(dhcp_json.status == 0 && dhcp_json.output == dns_json_status(auto.mode, auto.nameservers),
		'ordinary JSON status reports the live DHCP resolver after restoration')
	help := run(['/usr/bin/vinix-admin', 'help', 'network'], '', db, sam)
	t.check(help.status == 0 && help.output.contains('  network dns-json\n')
		&& help.output.contains('  network dns-review-static-json SERVERS\n')
		&& help.output.contains('  network dns-review-dhcp-json\n'), 'administrator help lists all JSON DNS commands')
	log := read_text('/var/log/vinix/auth.log')
	t.check(log.contains('uid=${alex.uid} run network-dns-static as alex: exit 0')
		&& log.contains('uid=${alex.uid} run network-dns-static as alex: exit 1')
		&& log.contains('uid=${alex.uid} run network-dns-dhcp as alex: exit 0')
		&& log.contains('uid=${alex.uid} run network-dns-dhcp as alex: exit 1')
		&& log.contains('uid=${sam.uid} run network-dns-static: denied'), 'audit names the actor and both DNS action outcomes')
	require_managed_dns_outcomes([.dns_static_apply_failed, .dns_static_applied, .dns_dhcp_apply_failed, .dns_dhcp_applied])!
	require_managed_dns_export()!
	private_journal := run(['/sbin/init', 'probe', 'read', dns_journal], '', db, sam)
	t.check(mode_of(dns_journal) == 0o600 && owner_of(dns_journal) == 0 && private_journal.status != 0,
		'ordinary account cannot read the private DNS events')
	t.info('Managed DNS authorization journal records one private outcome per authorized apply and exports fixed counts')
	t.info('DNS JSON status and reviews preserved resolver order, authorization and fingerprints')
}

fn scenario_managed_dns(mut t Test) {
	verify_managed_dns_profile(mut t) or { t.check(false, err.msg()) }
}
