// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import crypto.sha256
import json2
import os
import sourcecommand

const official_pin = 'd11f6b21c61b4274e182eb888883a8ba8acdbf820dcc7a6d82a7d9fc2fd2836d'
const minecraft_packages = ['gcompat', 'jemalloc', 'openal-soft-libs', 'glfw', 'freetype', 'harfbuzz',
	'mesa-dri-gallium', 'mesa-gl', 'mesa-egl', 'mesa-gbm', 'libx11', 'libxcursor', 'libxrandr',
	'libxinerama', 'libxi', 'libxxf86vm', 'wayland-libs-server']

struct Receipt {
	format               int
	index_archive_sha256 string
	signed_member_sha256 string
	apkindex_sha256      string
	apkindex_bytes       i64
	signature_algorithm  string
	signing_key          string
	signing_key_sha256   string
}

fn run_case(tool string, work string, name string, args []string, status int, diagnostic string) !sourcecommand.Output {
	mut argv := [tool, 'verify-index']
	argv << args
	result := sourcecommand.capture(argv, os.environ(), 30, 65536,
		unsafe { nil })!
	os.write_file(os.join_path(work, name + '.json'), json2.encode(result))!
	if result.status != status || (status != 0 && (result.stdout != ''
		|| !result.stderr.contains(diagnostic))) {
		return error('${name}: unexpected verifier response: ${result}')
	}
	println('PASS ${name}')
	return result
}

fn verify_fixture(tool string, inputs string, key string, work string, repository string) !Receipt {
	input := os.join_path(inputs, repository + '_APKINDEX')
	archive := input + '.tar.gz'
	result := run_case(tool, work, repository, [archive, key, official_pin], 0, '')!
	receipt := json2.decode[Receipt](result.stdout)!
	expanded := os.read_bytes(input)!
	if receipt.format != 1 || receipt.signature_algorithm != 'RSA'
		|| receipt.signing_key != os.file_name(key) || receipt.signing_key_sha256 != official_pin
		|| receipt.index_archive_sha256 != sha256.sum(os.read_bytes(archive)!).hex()
		|| receipt.apkindex_bytes != expanded.len || receipt.apkindex_sha256 != sha256.sum(expanded).hex() {
		return error('${repository} receipt does not match the retained Alpine inputs')
	}
	return receipt
}

fn signed_offset(bytes []u8, digest string) !int {
	// The signed payload starts at a gzip member header distinct from the
	// leading signature. Confirm the receipt binds the exact suffix bytes.
	for offset in 1 .. int_min(bytes.len - 3, 32 * 1024) {
		if bytes[offset] == 0x1f && bytes[offset + 1] == 0x8b && bytes[offset + 2] == 8
			&& sha256.sum(bytes[offset..]).hex() == digest {
			return offset
		}
	}
	return error('receipt does not identify the compressed signed member')
}

fn resolver_case(tool string, work string, name string, args []string, status int, diagnostic string) !string {
	result := sourcecommand.capture([tool, ...args], os.environ(), 60, 65536, unsafe { nil })!
	os.write_file(os.join_path(work, 'resolver-' + name + '.json'), json2.encode(result))!
	if result.status != status || (status == 0 && result.stderr != '')
		|| (status != 0 && (result.stdout != '' || !result.stderr.contains(diagnostic))) {
		return error('${name}: unexpected resolver response: ${result}')
	}
	println('PASS resolver-${name}')
	return result.stdout
}

fn qualify_resolver(tool string, saved_manifest string, inputs string, key string, work string) ! {
	main_index := os.join_path(inputs, 'main_APKINDEX')
	community_index := os.join_path(inputs, 'community_APKINDEX')
	main_signed := ['--signed-index', 'main', main_index + '.tar.gz', key, official_pin]
	community_signed := ['--signed-index=community', community_index + '.tar.gz', key, official_pin]
	main_raw := ['--index=main', main_index]
	community_raw := ['--index', 'community', community_index]
	signed := resolver_case(tool, work, 'signed', [...main_signed, ...community_signed,
		...minecraft_packages], 0, '')!
	raw := resolver_case(tool, work, 'legacy', [...main_raw, ...community_raw,
		...minecraft_packages], 0, '')!
	if signed != raw || signed != os.read_file(saved_manifest)! || signed.split_into_lines().len != 55
		|| !signed.contains('main\t') || !signed.contains('community\t') {
		return error('signed, raw and retained Minecraft manifests differ')
	}
	resolver_case(tool, work, 'wrong-pin', [...main_signed, '--signed-index=community',
		community_index + '.tar.gz', key, '0'.repeat(64), 'gcompat'], 1, 'SHA-256 pin mismatch')!
	resolver_case(tool, work, 'tampered', [...community_signed, '--signed-index=main',
		os.join_path(work, 'header-changed.tar.gz'), key, official_pin, 'gcompat'], 1,
		'RSA signature verification failed')!
	for mixed in [[...main_signed, ...community_raw], [...main_raw, ...community_signed]] {
		resolver_case(tool, work, if mixed[0] == '--signed-index' { 'signed-raw' } else { 'raw-signed' },
			[...mixed, 'gcompat'], 2, 'either --signed-index or --index')!
	}
	resolver_case(tool, work, 'missing-pin', main_signed[..4], 2, 'KEY_SHA256')!
	resolver_case(tool, work, 'unresolvable', [...main_signed, ...community_signed,
		'vinix-nonexistent-resolver-package'], 1, 'unresolved Alpine dependency')!
}

fn qualify(args []string) ! {
	if args.len !in [5, 7] {
		return error('usage: alpine-index-signature TOOL RETAINED_INDEX_DIR OFFICIAL_KEY OTHER_OFFICIAL_KEY FRESH_WORK [ALPINE_RESOLVE SAVED_PACKAGE_MANIFEST]')
	}
	tool := os.abs_path(args[0])
	inputs := os.abs_path(args[1])
	key := os.abs_path(args[2])
	other_key := os.abs_path(args[3])
	work := os.abs_path(args[4])
	os.mkdir(work)!
	main_receipt := verify_fixture(tool, inputs, key, work, 'main')!
	community := verify_fixture(tool, inputs, key, work, 'community')!
	signed_offset(os.read_bytes(os.join_path(inputs, 'community_APKINDEX.tar.gz'))!,
		community.signed_member_sha256)!

	archive := os.join_path(inputs, 'main_APKINDEX.tar.gz')
	other := os.read_bytes(other_key)!
	other_pin := sha256.sum(other).hex()
	run_case(tool, work, 'wrong-pin', [archive, key, other_pin], 1, 'SHA-256 pin mismatch')!
	run_case(tool, work, 'other-key-name', [archive, other_key, other_pin], 1,
		'does not name the pinned public key')!
	os.mkdir(os.join_path(work, 'other-key'))!
	impostor := os.join_path(work, 'other-key', os.file_name(key))
	os.write_file_array(impostor, other)!
	run_case(tool, work, 'other-key-bytes', [archive, impostor, other_pin], 1,
		'RSA signature verification failed')!

	mut bytes := os.read_bytes(archive)!
	offset := signed_offset(bytes, main_receipt.signed_member_sha256)!
	header_changed := os.join_path(work, 'header-changed.tar.gz')
	// Change the gzip mtime without altering its uncompressed content.
	bytes[offset + 4] ^= 1
	os.write_file_array(header_changed, bytes)!
	decoded := sourcecommand.capture(['tar', '-xOzf', header_changed, 'APKINDEX'], os.environ(),
		15, 4 * 1024 * 1024, unsafe { nil })!
	if decoded.status != 0
		|| sha256.sum(decoded.stdout.bytes()).hex() != main_receipt.apkindex_sha256 {
		return error('the independent tar reader did not reproduce the original index')
	}
	run_case(tool, work, 'header-changed', [header_changed, key, official_pin], 1,
		'RSA signature verification failed')!
	bytes[offset + 4] ^= 1

	unsigned := os.join_path(work, 'unsigned.tar.gz')
	os.write_file_array(unsigned, bytes[offset..])!
	run_case(tool, work, 'unsigned', [unsigned, key, official_pin], 1,
		'exceeds its expanded size limit')!
	signature_only := os.join_path(work, 'signature-only.tar.gz')
	os.write_file_array(signature_only, bytes[..offset])!
	run_case(tool, work, 'signature-only', [signature_only, key, official_pin], 1,
		'missing signed Alpine index gzip member')!
	suffix := os.join_path(work, 'extra-member.tar.gz')
	signature_member := bytes[..offset].clone()
	bytes << signature_member
	os.write_file_array(suffix, bytes)!
	run_case(tool, work, 'extra-member', [suffix, key, official_pin], 1,
		'RSA signature verification failed')!
	run_case(tool, work, 'missing-arguments', [archive, key], 2, 'Usage:')!
	if args.len == 7 {
		qualify_resolver(os.abs_path(args[5]), os.abs_path(args[6]), inputs, key, work)!
	}
}

fn main() {
	qualify(os.args[1..]) or {
		eprintln(err)
		exit(1)
	}
}
