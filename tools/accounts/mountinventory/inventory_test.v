// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module mountinventory

import json2
import os
import rand

const root_row = '17 3 0:41 / / rw,relatime shared:4 - ext2 /dev/vda1 rw\n'
const bind_row = r'24 17 0:41 /source\040one\134part /mnt/données\011tab\012line ro,nodev - ext2 /dev/vda1 rw,private_detail=hidden' + '\n'

fn test_mount_snapshot_preserves_attachment_identity_and_kernel_escapes() ! {
	result := parse_snapshot(root_row + bind_row)!
	assert result.version == 1 && result.mounts.len == 2
	assert result.mounts[0].id == 17 && result.mounts[0].parent_id == 3
	assert result.mounts[0].options == ['rw', 'relatime'] && !result.mounts[0].read_only
	row := result.mounts[1]
	assert row.id == 24 && row.parent_id == 17 && row.device_major == 0 && row.device_minor == 41
	assert row.root == r'/source\040one\134part'
	assert row.mount_point == r'/mnt/données\011tab\012line'
	assert row.read_only && row.options == ['ro', 'nodev']
	assert row.filesystem == 'ext2' && row.source == '/dev/vda1'
	assert !json2.encode(result).contains('private_detail')
}

fn test_mount_tokens_preserve_non_utf8_bytes_and_control_bytes_as_octal() ! {
	row := parse_snapshot(root_row.replace(' / / ', ' / /mnt/\xff\x1b\r '))!.mounts[0]
	assert row.mount_point == r'/mnt/\377\033\015'
	assert json2.decode[Mount](json2.encode(row))! == row
}

fn test_mount_snapshot_rejects_incomplete_or_inconsistent_rows() {
	for source in [
		'',
		'\n',
		root_row + '\n',
		root_row.trim_space(),
		root_row + root_row,
		root_row + bind_row.replace('24 17', '0 17'),
		root_row + bind_row.replace('24 17', '18446744073709551616 17'),
		root_row + bind_row.replace('0:41', '0:41:3'),
		root_row + bind_row.replace('0:41', '0:+41'),
		root_row + bind_row.replace(' ro,nodev ', ' ro,rw '),
		root_row + bind_row.replace(' ro,nodev ', ' rw,,nodev '),
		root_row + bind_row.replace(' - ', ' '),
		root_row + '24 17 0:41 / /mnt rw - ext2\n',
	] {
		if _ := parse_snapshot(source) {
			assert false, 'accepted a malformed mount inventory'
		}
	}
}

fn test_mount_snapshot_bounds_proc_file_reads() ! {
	dir := os.join_path(os.temp_dir(), 'vinix-mountinfo-${rand.uuid_v4()}')
	os.mkdir(dir, mode: 0o700)!
	defer { os.rmdir_all(dir) or {} }
	path := dir + '/mountinfo'
	os.write_file(path, root_row.repeat(snapshot_limit / root_row.len + 1))!
	read_snapshot(path) or {
		assert err.msg() == 'mount inventory exceeds the size limit'
		return
	}
	assert false, 'accepted an oversized mount inventory'
}
