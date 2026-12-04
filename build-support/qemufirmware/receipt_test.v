// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module qemufirmware

import json2

fn test_receipt_binds_each_file_and_does_not_attribute_local_bytes() ! {
	code := File{16, '1'.repeat(64)}
	variables := File{12, '2'.repeat(64)}
	notice := File{8, '3'.repeat(64)}
	mut files := {code_path: code, variables_path: variables, notice_path: notice}
	receipt := Receipt{format: 1, code: code, variables: variables, notice: notice}
	assert match_image(json2.encode(receipt), 'aarch64', files)!.inputs == receipt
	for path in [code_path, variables_path, notice_path] {
		file := files[path]
		files[path] = File{file.bytes + 1, file.sha256}
		match_image(json2.encode(receipt), 'aarch64', files) or {
			files[path] = file
			continue
		}
		return error('accepted a changed length for ${path}')
	}
	unattributed := Receipt{...receipt, notice: none}
	if _ := match_image(json2.encode(unattributed), 'aarch64', files) {
		return error('accepted a license omitted by the receipt')
	}
	files.delete(notice_path)
	assert match_image(json2.encode(unattributed), 'aarch64', files)!.inputs.upstream == none
	claimed := Receipt{...unattributed, upstream: Upstream{'005c61c0ef6f6ae615283440b4bb7be51b2c6ddd',
		'v11.1.3', 'edk2-stable202302'}}
	if _ := match_image(json2.encode(claimed), 'aarch64', files) {
		return error('attributed unrelated firmware to QEMU v11.1.3')
	}
	if _ := match_image(json2.encode(unattributed), 'x86_64', files) {
		return error('accepted AArch64 firmware provenance for x86-64')
	}
}
