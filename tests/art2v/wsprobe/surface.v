// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module wsprobe

import encoding.binary
import os

pub struct Frame {
pub:
	pixels   []u8
	sequence u32
}

pub fn frame(path string, width int, height int) !Frame {
	mut file := os.open(path)!
	defer { file.close() }
	header := file.read_bytes(48)
	if header.len != 48 || header[..4].bytestr() != 'VFS1'
		|| binary.little_endian_u32(header[12..16]) != u32(width)
		|| binary.little_endian_u32(header[16..20]) != u32(height)
		|| binary.little_endian_u32(header[20..24]) != u32(width * 4) {
		return error('invalid surface header')
	}
	sequence := binary.little_endian_u32(header[36..40])
	active := binary.little_endian_u32(header[28..32])
	if active > 1 || sequence == 0 { return error('surface has no complete frame') }
	frame_size := width * height * 4
	pixels := file.read_bytes_at(frame_size, 48 + u64(active) * u64(frame_size))
	if pixels.len != frame_size || pixels.all(it == 0) || file.read_bytes(48) != header {
		return error('frame is incomplete or changed during read')
	}
	return Frame{ pixels: pixels, sequence: sequence }
}

pub fn rss(pid int) !int {
	fields := os.read_file('/proc/${pid}/statm')!.fields()
	if fields.len < 2 || fields[1].int() <= 0 {
		return error('no resident pages for PID ${pid}')
	}
	return fields[1].int() * (os.page_size() / 1024)
}
