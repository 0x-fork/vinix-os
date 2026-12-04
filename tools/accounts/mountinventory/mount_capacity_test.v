// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module mountinventory

fn test_mountpoint_decodes_kernel_escapes_once() ! {
	assert decode_mount_path(r'/tmp/source\040mount\134part')! == r'/tmp/source mount\part'
	assert decode_mount_path(r'/tmp/source\134040mount')! == r'/tmp/source\040mount'
	assert decode_mount_path(r'/tmp/line\012tab\011%')! == '/tmp/line\ntab\t%'
	assert decode_mount_path(r'/\377')!.bytes() == [u8(47), 255]
}

fn test_invalid_mountpoint_escapes_are_rejected() {
	for invalid in [r'tmp/relative', r'/tmp/\01', r'/tmp/\888', r'/tmp/\777', r'/tmp/\000', r'/tmp/\057',
		'/tmp/\x00raw'] {
		if decoded := decode_mount_path(invalid) {
			assert false, 'unexpected usable path ${decoded}'
		}
	}
}
