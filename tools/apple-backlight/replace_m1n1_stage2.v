// SPDX-License-Identifier: GPL-2.0-or-later
module main

import compress.gzip
import crypto.sha256
import encoding.binary
import os

const stack_end = 'STACKBOT'
const fdt_magic = u32(0xd00dfeed)
const stage2_alignment = 0x4000

fn original_payload(image []u8) ![]u8 {
	for offset := stage2_alignment; offset + 40 <= image.len; offset += stage2_alignment {
		if image[offset - stack_end.len..offset].bytestr() == stack_end
			&& binary.big_endian_u32(image[offset..]) == fdt_magic {
			return image[offset..]
		}
	}
	return error('cannot find the installed stage 2 boundary followed by device trees')
}

fn check_payload(payload []u8) !int {
	mut cursor := 0
	mut trees := 0
	mut have_j313 := false
	for payload.len - cursor >= 40 && binary.big_endian_u32(payload[cursor..]) == fdt_magic {
		size := int(binary.big_endian_u32(payload[cursor + 4..]))
		if size < 40 || size > payload.len - cursor {
			return error('invalid embedded device tree size')
		}
		have_j313 = have_j313 || payload[cursor..cursor + size].bytestr().contains('apple,j313')
		cursor += size
		trees++
	}
	if !have_j313 {
		return error('embedded device trees lack the M1 Air J313')
	}
	uboot := gzip.decompress(payload[cursor..])!
	if uboot.len < 0x40 || uboot[0x38..0x3c].bytestr() != 'ARMd'
		|| !uboot.bytestr().contains('U-Boot') {
		return error('last payload must be a gzip-compressed ARM64 U-Boot image')
	}
	return trees
}

fn prepare(original_path string, stage2_path string, output_dir string) ! {
	original := os.read_bytes(original_path)!
	stage2 := os.read_bytes(stage2_path)!
	if stage2.len < stage2_alignment || stage2.len % stage2_alignment != 0
		|| !stage2.bytestr().ends_with(stack_end) {
		return error('replacement must be a raw m1n1.bin without embedded payloads')
	}
	if !stage2.bytestr().contains('dart: legacy display stream is not translating') {
		return error('replacement stage 2 is missing the locked M1 DCP DART support')
	}
	payload := original_payload(original)!
	trees := check_payload(payload)!
	mut candidate := stage2.clone()
	candidate << payload
	os.mkdir(output_dir)!
	output := os.join_path(output_dir, 'boot.bin')
	os.write_file_array(output, candidate) or {
		os.rm(output) or {}
		return err
	}
	println('Preserved ${trees} device trees and U-Boot. Payload SHA256 ${sha256.hexhash(payload.bytestr())}')
	println('${output} SHA256 ${sha256.hexhash(candidate.bytestr())}')
}

fn main() {
	if os.args.len != 4 {
		eprintln('Usage: replace_m1n1_stage2 ORIGINAL_BOOT_BIN FIXED_M1N1_BIN NEW_OUTPUT_DIRECTORY')
		exit(2)
	}
	prepare(os.args[1], os.args[2], os.args[3]) or {
		eprintln(err)
		exit(1)
	}
}
