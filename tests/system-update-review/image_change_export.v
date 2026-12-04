// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import crypto.sha256
import os
import tools.packages.pkgcore
import tools.sourcecommand

const retained_image_input_pin = '34c92f3efce3d6c203e013a15d7ae399ef430214ef31dd0af8646205cbaaa1e1'
const before_image_tag = 'iso-preview-2026-12-01'
const after_image_tag = 'iso-preview-2026-12-02'
const before_image_approval = 'a021047a9fb210e1d4a4741df31e30f5aece0c4bc9826a49374bb30ab44ac153'
const after_image_approval = '7f8fd84c1994a6cf08b2b18050ff0118da0c377d5701d2808e6737c5161ce2eb'

fn verify_retained_image_inputs(retained string) !string {
	pins := os.read_file(os.join_path(retained, 'input-sha256.txt'))!
	if sha256.hexhash(pins) != retained_image_input_pin {
		return error('historical image comparison input inventory differs from its pin')
	}
	for entry in pins.split_into_lines() {
		digest, name := entry.split_once('  ') or { return error('invalid retained input inventory') }
		if pkgcore.hash_file(os.join_path(retained, 'inputs', name))! != digest {
			return error('retained image comparison input differs: ${name}')
		}
	}
	return pins
}

fn record_image_export(state string, label string, argv []string) !sourcecommand.Output {
	result := sourcecommand.capture(argv, os.environ(), 60, pkgcore.max_metadata, unsafe { nil })!
	os.write_file(os.join_path(state, '${label}.out'), result.stdout)!
	os.write_file(os.join_path(state, '${label}.err'), result.stderr)!
	os.write_file(os.join_path(state, '${label}.status'), '${result.status}\n')!
	return result
}

fn expect_image_export(state string, label string, argv []string, expected string) ! {
	result := record_image_export(state, label, argv)!
	if result.status != 0 || result.stderr != '' || result.stdout != expected {
		return error('${label} differs from expected image comparison output')
	}
}

fn refuse_image_export(state string, label string, argv []string, reason string) ! {
	result := record_image_export(state, label, argv)!
	if result.status != 1 || result.stdout != '' || !result.stderr.contains(reason) {
		return error('${label} was not refused with empty stdout and the expected diagnostic')
	}
}

fn change_image_test_byte(path string) ! {
	mut candidate := os.open_file(path, 'r+')!
	defer { candidate.close() }
	// Both retained fixtures are nonempty. Leave their length intact.
	first := candidate.read_bytes(1)
	if first.len != 1 { return error('cannot read candidate fixture byte') }
	candidate.seek(0, .start)!
	candidate.write([first[0] ^ u8(1)])!
}

fn qualify_image_change_export(update string, retained string, state string) ! {
	executable := os.find_abs_path_of_executable(update)!
	os.mkdir(state, mode: 0o700)!
	os.write_file(os.join_path(state, 'input-sha256.txt'), verify_retained_image_inputs(retained)!)!
	inputs := os.join_path(retained, 'inputs')
	signers := os.join_path(inputs, 'allowed-signers')
	before := [os.join_path(inputs, '${before_image_tag}-approved'),
		os.join_path(inputs, '${before_image_tag}-review.json'), before_image_approval]
	after := [os.join_path(inputs, '${after_image_tag}-approved'),
		os.join_path(inputs, '${after_image_tag}-review.json'), after_image_approval]
	prefix := [executable, 'export-image-changes', signers]
	changes := '{"format":1,"added":0,"removed":0,"changed":2}\n'
	expect_image_export(state, 'forward', [...prefix, ...before, ...after], changes)!
	expect_image_export(state, 'reverse', [...prefix, ...after, ...before], changes)!
	expect_image_export(state, 'identical', [...prefix, ...before, ...before],
		'{"format":1,"added":0,"removed":0,"changed":0}\n')!
	expect_image_export(state, 'detailed', [executable, 'compare-images', signers, ...before, ...after],
		os.read_file(os.join_path(retained, 'qualified-forward.json'))!)!
	refuse_image_export(state, 'wrong-pin', [...prefix, ...before[..2], after_image_approval, ...after],
		'before image: system update review fingerprint differs')!

	work := sourcecommand.temporary('vinix-image-export-refusal')!
	defer { os.rmdir_all(work) or {} }
	for name in ['SHA256SUMS', 'SHA256SUMS.sig', 'vinix-amd64.iso', 'vinix-image-amd64.json'] {
		os.cp(os.join_path(after[0], name), work)!
	}
	for label, name in {
		'changed-inventory': 'vinix-image-amd64.json'
		'changed-iso':       'vinix-amd64.iso'
	} {
		candidate := os.join_path(work, name)
		change_image_test_byte(candidate)!
		os.write_file(os.join_path(state, '${label}.sha256'), '${pkgcore.hash_file(candidate)!}  ${name}\n')!
		reason := if label == 'changed-inventory' {
			'after image: vinix-image-amd64.json differs from the signed checksums'
		} else {
			'after image: staged ISO must match the signed image inventory'
		}
		refuse_image_export(state, label, [...prefix, ...before, work, ...after[1..]], reason)!
		os.cp(os.join_path(after[0], name), candidate)!
	}
	os.write_file(os.join_path(state, 'input-sha256-after.txt'), verify_retained_image_inputs(retained)!)!
	println('x86-64 signed image change export, detailed comparison and refusal checks PASS')
}
