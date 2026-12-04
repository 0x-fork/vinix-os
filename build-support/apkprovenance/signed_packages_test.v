// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module apkprovenance

import compress.gzip
import crypto.sha1
import encoding.base64
import os
import sourcecommand

fn test_signed_apk_selectors_require_safe_paths_and_supported_identity() ! {
	identity := 'Q1' + base64.encode([]u8{len: 20})
	assert signed_package_row('main', 'sample-1.apk', identity)! == 'main\tsample-1.apk\t${identity}\n'
	for invalid in ['Q2' + identity[2..], '', identity[..28] + '/=', identity[..29] + ' ',
		'Q1' + base64.encode([]u8{len: 21})] {
		if _ := signed_package_row('main', 'sample-1.apk', invalid) {
			assert false, 'accepted an invalid package identity'
		}
	}
	for invalid in ['../sample.apk', 'outside/file.apk', 'sample\tpath.apk', 'sample.tar.gz'] {
		if _ := signed_package_row('main', invalid, identity) {
			assert false, 'accepted an invalid package path'
		}
	}
}

fn test_real_alpine_package_requires_its_own_valid_signature() ! {
	retained := os.getenv('VINIX_ALPINE_APK_TEST_INPUT')
	if retained == '' { return }
	key := os.getenv('VINIX_ALPINE_APK_TEST_KEY')
	pin := os.getenv('VINIX_ALPINE_APK_TEST_PIN')
	filename := os.file_name(retained)
	work := os.abs_path(sourcecommand.temporary('vinix-apk-signature-test')!)
	defer { os.rmdir_all(work) or {} }
	archive := os.read_bytes(retained)!
	signature_size := gzip_member_size(archive, max_signature_tar)!
	control_size := gzip_member_size(archive[signature_size..], max_apk_control)!
	identity := 'Q1' + base64.encode(sha1.sum(archive[signature_size..signature_size + control_size]))
	selection := work + '/selection.tsv'
	os.write_file(selection, signed_package_row('main', filename, identity)!)!
	os.write_file_array(work + '/' + filename, archive)!
	assert verify_packages('aarch64', selection, work, work + '/verified', key, pin)! == 1
	assert os.read_bytes(work + '/verified/' + filename + '.tar.gz')! == archive[signature_size + control_size..]
	if _ := verify_packages('aarch64', selection, work, work + '/verified', key, pin) {
		assert false, 'replaced an existing payload directory'
	}
	assert os.exists(work + '/verified/' + filename + '.tar.gz')

	// Keep the selected control and payload bytes intact, and recompress
	// just the signature member with a change to its RSA signature body.
	mut signature := gzip.decompress(archive[..signature_size])!
	assert signature.len > 512
	signature[512] ^= 1
	mut altered := gzip.compress(signature)!
	altered << archive[signature_size..]
	os.write_file_array(work + '/' + filename, altered)!
	if _ := verify_packages('aarch64', selection, work, work + '/refused', key, pin) {
		assert false, 'accepted the package with an altered RSA signature'
	} else {
		assert err.msg().contains('Alpine package RSA signature verification failed')
	}
	assert !os.exists(work + '/refused')
}

fn test_real_alpine_package_key_override_only_applies_to_its_named_archive() ! {
	retained := os.getenv('VINIX_ALPINE_APK_TEST_INPUT')
	if retained == '' { return }
	key := os.getenv('VINIX_ALPINE_APK_TEST_KEY')
	pin := os.getenv('VINIX_ALPINE_APK_TEST_PIN')
	filename := os.file_name(retained)
	work := os.abs_path(sourcecommand.temporary('vinix-apk-key-test')!)
	defer { os.rmdir_all(work) or {} }
	archive := os.read_bytes(retained)!
	sig_size := gzip_member_size(archive, max_signature_tar)!
	control_size := gzip_member_size(archive[sig_size..], max_apk_control)!
	identity := 'Q1' + base64.encode(sha1.sum(archive[sig_size..sig_size + control_size]))
	selection := work + '/selection.tsv'
	os.write_file(selection, signed_package_row('main', filename, identity)!)!
	os.write_file_array(work + '/' + filename, archive)!
	different_key_name := work + '/test-different-signer.rsa.pub'
	os.cp(key, different_key_name)!
	override := PackageKey{filename, key, pin}
	assert verify_packages('aarch64', selection, work, work + '/verified', different_key_name, pin,
		package_keys: [override],
	)! == 1
	other := PackageKey{'other.apk', key, pin}
	if _ := verify_packages('aarch64', selection, work, work + '/refused', different_key_name, pin,
		package_keys: [other],
	) {
		assert false, 'accepted a signer pinned for a different archive'
	} else {
		assert err.msg().contains('does not name the pinned public key')
	}
	assert !os.exists(work + '/refused')
	if _ := verify_packages('aarch64', selection, work, work + '/repeated', different_key_name, pin,
		package_keys: [override, override],
	) {
		assert false, 'accepted two key pins for one archive'
	}
	assert !os.exists(work + '/repeated')
}
