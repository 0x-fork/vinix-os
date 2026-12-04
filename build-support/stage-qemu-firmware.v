// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import json2
import os
import qemufirmware
import tools.packages.pkgcore

fn stage_input(staging string, input string, destination string, pin string) !qemufirmware.File {
	path := staging + destination
	os.mkdir_all(os.dir(path))!
	pkgcore.copy_file(input, path, 0, ~u64(0))!
	bytes := os.lstat(path)!.size
	sha256 := pkgcore.hash_file(path)!
	if bytes == 0 || (pin != '' && pin != sha256) {
		return error('empty or mismatched QEMU firmware input: ${destination}')
	}
	os.chmod(path, 0o644)!
	return qemufirmware.File{bytes, sha256}
}

fn stage(staging string, code_path string, variables_path string, bundled bool) ! {
	if staging == '' || os.real_path(staging) == '/' || !os.is_dir(staging) {
		return error('expected a private QEMU staging directory')
	}
	code_source := os.real_path(code_path)
	variables_source := os.real_path(variables_path)
	code := stage_input(staging, code_source, qemufirmware.code_path,
		os.getenv('VINIX_QEMU_FIRMWARE_CODE_SHA256'))!
	variables := stage_input(staging, variables_source, qemufirmware.variables_path,
		os.getenv('VINIX_QEMU_FIRMWARE_VARS_SHA256'))!
	mut notice_source := os.getenv('VINIX_QEMU_FIRMWARE_LICENSE')
	if notice_source == '' && bundled && os.dir(code_source) == os.dir(variables_source) {
		adjacent := os.join_path(os.dir(code_source), 'edk2-licenses.txt')
		if os.exists(adjacent) { notice_source = adjacent }
	}
	notice_pin := os.getenv('VINIX_QEMU_FIRMWARE_LICENSE_SHA256')
	if notice_source == '' && notice_pin != '' {
		return error('QEMU firmware license pin requires a notice')
	}
	mut notice := ?qemufirmware.File(none)
	if notice_source != '' {
		notice = stage_input(staging, os.real_path(notice_source), qemufirmware.notice_path,
			notice_pin)!
	}
	receipt := qemufirmware.Receipt{
		format:    1
		code:      code
		variables: variables
		notice:    notice
		upstream:  qemufirmware.upstream_identity(code, variables, notice)
	}
	path := staging + qemufirmware.receipt_path
	os.mkdir_all(os.dir(path))!
	os.write_file(path, json2.encode(receipt) + '\n')!
	os.chmod(path, 0o644)!
}

fn main() {
	if os.args.len != 5 || os.args[4] !in ['bundled', 'explicit'] {
		eprintln('usage: stage-qemu-firmware STAGING CODE VARIABLES bundled|explicit')
		exit(2)
	}
	stage(os.args[1], os.args[2], os.args[3], os.args[4] == 'bundled') or {
		eprintln('stage-qemu-firmware: ${err}')
		exit(1)
	}
}
