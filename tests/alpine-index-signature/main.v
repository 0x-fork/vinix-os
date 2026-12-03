// SPDX-License-Identifier: GPL-2.0-or-later
module main

import crypto.sha256
import json2
import os
import sourcecommand

const official_pin = 'd11f6b21c61b4274e182eb888883a8ba8acdbf820dcc7a6d82a7d9fc2fd2836d'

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

fn qualify(args []string) ! {
	if args.len != 5 {
		return error('usage: alpine-index-signature TOOL RETAINED_INDEX_DIR OFFICIAL_KEY OTHER_OFFICIAL_KEY FRESH_WORK')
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
}

fn main() {
	qualify(os.args[1..]) or {
		eprintln(err)
		exit(1)
	}
}
