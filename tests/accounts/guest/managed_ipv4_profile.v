// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import authclient
import authproto
import encoding.binary
import json2
import os

#include <net/if.h>
#include <sys/ioctl.h>

const ipv4_profile_set = u64(0x89f2)
const boot_ipv4_profile = '10.0.2.6/28,10.0.2.3'
const replacement_ipv4_profile = '10.0.2.22/29,10.0.2.18'

struct Ipv4ProfileJsonFixture {
	address string
	prefix  int
	gateway string
}

struct Ipv4StatusJsonFixture {
	version        int
	interface_name string @[json: 'interface']
	index          u32
	mac            string
	profile        Ipv4ProfileJsonFixture
}

struct Ipv4ReviewJsonFixture {
	version        int
	interface_name string @[json: 'interface']
	index          u32
	mac            string
	before         Ipv4ProfileJsonFixture
	after          Ipv4ProfileJsonFixture
	fingerprint    string
}

fn require_ipv4_json_status(result Ran, expected Ipv4ProfileJsonFixture) !Ipv4StatusJsonFixture {
	if result.status != 0 { return error('IPv4 JSON status failed: ${result.output}') }
	status := json2.decode[Ipv4StatusJsonFixture](result.output)!
	if status.version != 1 || status.interface_name != 'eth0' || status.index != 2
		|| status.mac.len != 12 || status.profile != expected
		|| result.output != json2.encode(status) + '\n' {
		return error('unexpected IPv4 JSON status: ${result.output}')
	}
	return status
}

fn require_ipv4_json_review(result Ran, before Ipv4StatusJsonFixture, after Ipv4ProfileJsonFixture) !string {
	if result.status != 0 { return error('IPv4 JSON review failed: ${result.output}') }
	review := json2.decode[Ipv4ReviewJsonFixture](result.output)!
	if review.version != 1 || review.interface_name != before.interface_name || review.index != before.index
		|| review.mac != before.mac || review.before != before.profile || review.after != after
		|| review.fingerprint.len != 64 || result.output != json2.encode(review) + '\n' {
		return error('unexpected IPv4 JSON review: ${result.output}')
	}
	return review.fingerprint
}

fn profile_ioctl_denial(namespace bool) int {
	fd := C.socket(C.AF_INET, C.SOCK_DGRAM, 0)
	if fd < 0 { return 1 }
	defer { C.close(fd) }
	if namespace && C.unshare(C.CLONE_NEWNET) != 0 { return 2 }
	if C.ioctl(fd, ipv4_profile_set, voidptr(0)) == 0 || C.errno != C.EPERM { return 3 }
	if namespace {
		status := run(['/usr/sbin/vinix-system', 'ipv4', 'profile-json'], '', none, none)
		if status.status == 0 || status.output.contains('"version":') { return 4 }
	}
	return 0
}

fn profile_wire_denial(fingerprint string) int {
	mut response := authclient.ask_root(authclient.default_socket, authproto.op_run,
		'network-ipv4-profile'.bytes(), []u8{}, []u8{}, fingerprint.bytes(), replacement_ipv4_profile.bytes()) or { return 1 }
	defer { response.close() }
	return if response.code == authproto.status_denied { 0 } else { 2 }
}

fn eth0_ipv4(fd int, request u64) !u32 {
	mut query := []u8{len: 40}
	copy(mut query, 'eth0'.bytes())
	if C.ioctl(fd, request, query.data) != 0 || query[16] != u8(C.AF_INET) {
		return error('standard eth0 interface query failed')
	}
	return binary.little_endian_u32_at(query, 20)
}

fn qualify_live_ipv4_profile(mut t Test) ! {
	os.write_file(test_active_resolver, static_boot_resolver)!
	wait_for_gateway_transfer()!
	gateway_transfer_from('10.0.2.6')!
	ipv6 := gateway_ipv6_addresses()
	if ipv6.len != 2 { return error('missing loopback or external link-local IPv6') }
	db := t.make_accounts()
	alex := must_user(db, 'alex')
	sam := must_user(db, 'sam')
	t.start_authd()
	cli := [admin_program, 'network']
	before := Ipv4ProfileJsonFixture{'10.0.2.6', 28, '10.0.2.3'}
	after := Ipv4ProfileJsonFixture{'10.0.2.22', 29, '10.0.2.18'}
	before_status := require_ipv4_json_status(run([...cli, 'ipv4-profile-json'], '', db, sam), before)!
	root_status := require_ipv4_json_status(run(['/usr/sbin/vinix-system', 'ipv4', 'profile-json'], '', none, none), before)!
	t.check(root_status == before_status, 'root and ordinary account see the same live IPv4 status')
	review := run([...cli, 'ipv4-profile-review', replacement_ipv4_profile], '', db, sam)
	json_review := run([...cli, 'ipv4-profile-review-json', replacement_ipv4_profile], '', db, sam)
	fingerprint := require_ipv4_json_review(json_review, before_status, after)!
	if !t.check(review.status == 0 && hosts_fingerprint(review.output) == fingerprint
		&& review.output.contains('mac\t${before_status.mac}\n')
		&& review.output.contains('address\t10.0.2.6/28\ngateway\t10.0.2.3\n')
		&& review.output.contains('proposed-address\t10.0.2.22/29\nproposed-gateway\t10.0.2.18\n'),
		'ordinary account reviewed the entire profile: ${review.output}') {
		return
	}
	bad := run([...cli, 'ipv4-profile-review-json', '10.0.2.22/29,10.0.2.3'], '', db, sam)
	unchanged := run([...cli, 'ipv4-profile-review-json', boot_ipv4_profile], '', db, sam)
	wrong_link := run([...cli, 'ipv4-profile-json', 'eth1'], '', db, sam)
	t.check(bad.status != 0 && bad.output.contains('same subnet') && !bad.output.contains('"version":')
		&& unchanged.status != 0 && !unchanged.output.contains('"version":')
		&& wrong_link.status == 2 && !wrong_link.output.contains('"version":'),
		'JSON reads reject an off-link gateway, an unchanged review and interface overrides')
	apply := [...cli, 'ipv4-profile-apply', fingerprint, replacement_ipv4_profile]
	denied := run(apply, sam_password + '\n', db, sam)
	t.check(denied.status != 0 && denied.output.contains('not permitted'), 'ordinary account cannot authorize the profile')
	wired := run(['/sbin/init', 'profile-wire-denial', fingerprint], '', db, sam)
	t.check(wired.status == 0, 'the daemon denies the ordinary account directly')
	ordinary := run(['/sbin/init', 'profile-ioctl-denial', 'ordinary'], '', db, sam)
	isolated := run(['/sbin/init', 'profile-ioctl-denial', 'namespace'], '', none, none)
	t.check(ordinary.status == 0 && isolated.status == 0,
		'kernel denies ordinary and isolated root writes and isolated JSON reads')
	require_ipv4_apply_outcomes([])!
	changed_request := run([...cli, 'ipv4-profile-apply', fingerprint, '10.0.2.21/29,10.0.2.18'],
		alex_password + '\n', db, alex)
	t.check(changed_request.status != 0 && changed_request.output.contains('review differs'), 'review binds the proposed address')

	fd := C.socket(C.AF_INET, C.SOCK_DGRAM, 0)
	if fd < 0 { return error('cannot open profile control socket') }
	defer { C.close(fd) }
	mut wire := []u8{len: 72}
	if C.ioctl(fd, gateway_get, wire.data) != 0 { return error('cannot capture original profile') }
	mut gateway_wire := wire[..64].clone()
	binary.little_endian_put_u32_at(mut gateway_wire, 0x0d02000a, 56)
	binary.little_endian_put_u32_at(mut wire, 0x1602000a, 56)
	binary.little_endian_put_u32_at(mut wire, 0xff00ffff, 60)
	binary.little_endian_put_u32_at(mut wire, 0x1202000a, 64)
	t.check(C.ioctl(fd, ipv4_profile_set, wire.data) != 0 && C.errno == C.EINVAL,
		'kernel rejects a noncontiguous mask')
	binary.little_endian_put_u32_at(mut wire, 0xf8ffffff, 60)
	binary.little_endian_put_u32_at(mut wire, 1, 68)
	t.check(C.ioctl(fd, ipv4_profile_set, wire.data) != 0 && C.errno == C.EINVAL,
		'kernel rejects nonzero reserved data')
	binary.little_endian_put_u32_at(mut wire, 0, 68)
	t.check(eth0_ipv4(fd, u64(C.SIOCGIFADDR))! == 0x0602000a
		&& eth0_ipv4(fd, u64(C.SIOCGIFNETMASK))! == 0xf0ffffff,
		'failed updates left the address and mask intact')
	gateway_transfer_from('10.0.2.6')!

	success := run(apply, alex_password + '\n', db, alex)
	if !t.check(success.status == 0, 'administrator applied the reviewed profile: ${success.output}') {
		return
	}
	status := run([...cli, 'ipv4-profile'], '', db, sam)
	t.check(status.status == 0 && status.output.contains('address\t10.0.2.22/29\ngateway\t10.0.2.18\n')
		&& eth0_ipv4(fd, u64(C.SIOCGIFADDR))! == 0x1602000a
		&& eth0_ipv4(fd, u64(C.SIOCGIFNETMASK))! == 0xf8ffffff,
		'live status and standard interface queries report the replacement')
	after_status := require_ipv4_json_status(run([...cli, 'ipv4-profile-json'], '', db, sam), after)!
	gateway_transfer_from('10.0.2.22')!
	t.check(C.ioctl(fd, ipv4_profile_set, wire.data) != 0 && C.errno == C.EAGAIN,
		'kernel refuses a stale profile snapshot')

	restore := run([...cli, 'ipv4-profile-review-json', boot_ipv4_profile], '', db, sam)
	restore_fingerprint := require_ipv4_json_review(restore, after_status, before)!
	restored := run([...cli, 'ipv4-profile-apply', restore_fingerprint,
		boot_ipv4_profile],
		alex_password + '\n', db, alex)
	if !t.check(restore.status == 0 && restored.status == 0,
		'fresh review restored the original profile: ${restored.output}') {
		return
	}
	restored_json := require_ipv4_json_status(run([...cli, 'ipv4-profile-json'], '', db, sam), before)!
	t.check(restored_json == before_status, 'ordinary JSON status shows the restored profile')
	gateway_transfer_from('10.0.2.6')!
	t.check(C.ioctl(fd, gateway_set, gateway_wire.data) != 0 && C.errno == C.EAGAIN,
		'profile updates also invalidate an earlier gateway snapshot after restoration')
	replayed := run(apply, alex_password + '\n', db, alex)
	t.check(replayed.status != 0 && replayed.output.contains('review differs'),
		'profile review cannot replay after restoration')
	t.check(gateway_ipv6_addresses() == ipv6 && read_text(test_active_resolver) == static_boot_resolver
		&& !os.exists(test_dhcp_resolver), 'IPv6 and static resolver state are preserved')
	audit := read_text('/var/log/vinix/auth.log')
	t.check(audit.contains('uid=${alex.uid} run network-ipv4-profile as alex: exit 0')
		&& audit.contains('uid=${sam.uid} run network-ipv4-profile: denied'),
		'authentication audit attributes accepted and denied requests')
	help := run([admin_program, 'help', 'network'], '', db, sam)
	t.check(help.status == 0 && help.output.contains('  network ipv4-profile-json\n')
		&& help.output.contains('  network ipv4-profile-review-json ADDRESS/PREFIX,GATEWAY\n'),
		'network help lists live IPv4 JSON status and review')
	require_ipv4_apply_outcomes([.ipv4_profile_apply_failed, .ipv4_profile_applied, .ipv4_profile_applied,
		.ipv4_profile_apply_failed])!
	journal_denied := run(['/sbin/init', 'ipv4-apply-journal-denial'], '', db, sam)
	t.check(journal_denied.status == 0, 'ordinary account cannot read the private IPv4 apply journal')
	t.info('IPv4 profile applies recorded private success and failure outcomes and count-only export')
	t.info('TFTP completed from each assigned address and again after restoration')
	t.info('IPv4 JSON status and reviews preserved authorization, scope and fingerprints')
}

fn scenario_managed_ipv4_profile(mut t Test) {
	qualify_live_ipv4_profile(mut t) or { t.check(false, err.msg()) }
}
