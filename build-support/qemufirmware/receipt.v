// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module qemufirmware

import crypto.sha256
import json2

pub const receipt_path = '/usr/share/vinix/provenance/qemu-firmware.json'
pub const code_path = '/usr/share/qemu/edk2-aarch64-code.fd'
pub const variables_path = '/usr/share/qemu/edk2-arm-vars.fd'
pub const notice_path = '/usr/share/licenses/qemu-edk2/edk2-licenses.txt'
pub const max_receipt_bytes = 4096

pub struct File {
pub:
	bytes  u64    @[required]
	sha256 string @[required]
}

pub struct Upstream {
pub:
	qemu_commit string @[required]
	qemu_tag    string @[required]
	edk2_tag    string @[required]
}

pub struct Receipt {
pub:
	format    int       @[required]
	code      File      @[required]
	variables File      @[required]
	notice    ?File     @[omitempty]
	upstream  ?Upstream @[omitempty]
}

pub struct Layer {
pub:
	receipt_sha256 string
	inputs         Receipt
}

pub fn member_path(path string) bool {
	return path in [code_path, variables_path, notice_path]!
}

// Identify the upstream source when the complete tuple matches the fixed QEMU release.
pub fn upstream_identity(code File, variables File, notice ?File) ?Upstream {
	if code == (File{67108864, '47765fe344818cbc464b1c14ae658fb4b854f5c2ceffa982411731eb4865594d'})
		&& variables == (File{67108864, 'b3b855c5a80310168051164986855692d1bdb06e67619856177965cd87c6774f'})
		&& notice == ?File(File{42903, '1ddeaed2e7d2e9ecb960bdfc1b8ee45387aff70d056d985d145949af3951657c'}) {
		return Upstream{'005c61c0ef6f6ae615283440b4bb7be51b2c6ddd', 'v11.1.3', 'edk2-stable202302'}
	}
	return none
}

fn valid_file(file File) bool {
	if file.bytes == 0 || file.sha256.len != 64 { return false }
	for byte in file.sha256 {
		if !(byte >= `0` && byte <= `9`) && !(byte >= `a` && byte <= `f`) { return false }
	}
	return true
}

pub fn match_image(text string, architecture string, files map[string]File) !Layer {
	if architecture != 'aarch64' || text.len == 0 || text.len > max_receipt_bytes {
		return error('invalid AArch64 QEMU firmware receipt')
	}
	receipt := json2.decode[Receipt](text, strict: true)!
	if receipt.format != 1 || !valid_file(receipt.code) || !valid_file(receipt.variables) {
		return error('invalid QEMU firmware receipt or digest')
	}
	if claimed := receipt.upstream {
		if ?Upstream(claimed) != upstream_identity(receipt.code, receipt.variables, receipt.notice) {
			return error('invalid QEMU firmware source identity')
		}
	}
	if files[code_path] != receipt.code || files[variables_path] != receipt.variables {
		return error('QEMU firmware bytes differ from their receipt')
	}
	if notice := receipt.notice {
		if !valid_file(notice) || files[notice_path] != notice {
			return error('QEMU firmware license differs from its receipt')
		}
	} else if notice_path in files {
		return error('QEMU firmware license is missing from its receipt')
	}
	return Layer{sha256.hexhash(text), receipt}
}
