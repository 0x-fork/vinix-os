// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module asahipolicy

import crypto.sha256
import encoding.binary
import os
import time

fn m1n1_branding_fixture() []u8 {
	mut image := []u8{len: 2 * m1n1_alignment}
	copy(mut image[12..], '##m1n1_ver##fixture\x00'.bytes())
	copy(mut image[m1n1_alignment..], 'stock bitmap'.bytes())
	copy(mut image[image.len - 8..], 'STACKBOT'.bytes())
	return image
}

fn test_blanking_m1n1_splash_preserves_the_chainload_config_and_payload() {
	pixels := 'stock bitmap'
	signatures := [SplashSignature{pixels.len, sha256.hexhash(pixels)}]
	mut stage1 := m1n1_branding_fixture()
	stage1 << 'chainload=fixture;m1n1/boot.bin\n\x00\x00\x00\x00'.bytes()
	mut stage2 := m1n1_branding_fixture()
	stage2 << m1n1_logo_payload_magic.bytes()
	stage2 << []u8{len: m1n1_logo_payload_size, init: 0xff}
	stage2 << '\xd0\x0d\xfe\xedDevice tree and U-Boot'.bytes()
	for index, input in [stage1, stage2] {
		mut expected := input.clone()
		copy(mut expected[m1n1_alignment..], []u8{len: pixels.len})
		if index == 1 {
			copy(mut expected[2 * m1n1_alignment + m1n1_logo_payload_magic.len..], []u8{len: m1n1_logo_payload_size})
		}
		mut actual := input.clone()
		blank_m1n1_splash(mut actual, signatures)!
		assert actual == expected
	}
}

fn test_invalid_m1n1_image_is_rejected_before_blanking_pixels() {
	pixels := 'stock bitmap'
	signatures := [SplashSignature{pixels.len, sha256.hexhash(pixels)}]
	mut stage := m1n1_branding_fixture()
	stage << m1n1_logo_payload_magic.bytes()
	stage << 'truncated'.bytes()
	original := stage.clone()
	if _ := blank_m1n1_splash(mut stage, signatures) {
		assert false
	}
	assert stage == original
	if _ := blank_m1n1_splash(mut stage, m1n1_splash_signatures) {
		assert false
	}
	assert stage == original
}

fn test_startup_picker_icon_sizes() {
	directory := os.join_path(os.temp_dir(), 'vinix-picker-test-${os.getpid()}-${time.ticks()}')
	os.mkdir(directory)!
	defer { os.rmdir_all(directory) or {} }
	write_picker_icon(directory)!
	icon := os.read_bytes(os.join_path(directory, 'logo.icns'))!
	assert icon[..4].bytestr() == 'icns'
	assert binary.big_endian_u32(icon[4..]) == u32(icon.len)
	mut offset := 8
	for kind, size in {
		'icp4': u32(16)
		'icp5': 32
		'ic07': 128
		'ic08': 256
		'ic09': 512
	} {
		assert icon[offset..offset + 4].bytestr() == kind
		assert icon[offset + 8..offset + 16].bytestr() == '\x89PNG\x0d\x0a\x1a\x0a'
		assert binary.big_endian_u32(icon[offset + 24..]) == size
		assert binary.big_endian_u32(icon[offset + 28..]) == size
		offset += int(binary.big_endian_u32(icon[offset + 4..]))
	}
	assert offset == icon.len
}
