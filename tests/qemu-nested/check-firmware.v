// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import os
import qemufirmware
import tarstream

fn firmware_archive_path(name string) !string {
	if name in ['.', './']! { return '/' }
	path := name.trim_string_left('./')
	if path.split('/').any(it in ['', '.', '..']!) {
		return error('noncanonical outer initramfs path: ${name}')
	}
	return '/' + path
}

fn check_firmware(archive string, expected string) !qemufirmware.Layer {
	mut reader := tarstream.open_plain_bounded(archive, qemufirmware.max_receipt_bytes)!
	defer { reader.close() }
	mut receipt_seen := false
	mut files := map[string]qemufirmware.File{}
	for {
		entry := reader.next() or {
			if err is tarstream.End { break }
			return err
		}
		path := firmware_archive_path(entry.name)!
		if path == qemufirmware.receipt_path {
			if receipt_seen || !entry.regular() || entry.size != expected.len {
				return error('invalid firmware receipt in outer initramfs')
			}
			mut bytes := []u8{len: expected.len}
			if reader.read(mut bytes)! != expected.len || bytes.bytestr() != expected {
				return error('outer initramfs firmware receipt differs from the expected receipt')
			}
			receipt_seen = true
		} else if qemufirmware.member_path(path) {
			if path in files || !entry.regular() || entry.size <= 0 {
				return error('invalid firmware file in outer initramfs: ${path}')
			}
			files[path] = qemufirmware.File{u64(entry.size), reader.digest()!}
		}
	}
	if !receipt_seen { return error('outer initramfs lacks a firmware receipt') }
	return qemufirmware.match_image(expected, 'aarch64', files)!
}

fn verify() ! {
	if os.args.len != 3 {
		return error('usage: check-firmware OUTER_INITRAMFS EXPECTED_RECEIPT')
	}
	size := os.file_size(os.args[2])
	if size == 0 || size > qemufirmware.max_receipt_bytes {
		return error('invalid expected firmware receipt size')
	}
	layer := check_firmware(os.args[1], os.read_file(os.args[2])!)!
	println('NESTED FIRMWARE PASS ${layer.receipt_sha256}')
}

fn main() {
	verify() or {
		eprintln(err)
		exit(1)
	}
}
