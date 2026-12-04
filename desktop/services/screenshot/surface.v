// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import encoding.binary
import os

#include <sys/stat.h>

fn C.pread(int, voidptr, uint, i64) i64
fn C.fstat(int, &C.stat) int

const surface_header_size = 48

// Vinix shared images contain a header and two little-endian XRGB8888 buffers.
fn surface_mode(header []u8, size u64) !Mode {
	width := u64(binary.little_endian_u32(header[12..16]))
	height := u64(binary.little_endian_u32(header[16..20]))
	pitch := u64(binary.little_endian_u32(header[20..24]))
	active := u64(binary.little_endian_u32(header[28..32]))
	buffer_size := u64(binary.little_endian_u32(header[40..44]))
	if binary.little_endian_u32(header[..4]) != 0x31534656 || binary.little_endian_u32(header[4..8]) != 1
		|| binary.little_endian_u32(header[8..12]) != surface_header_size
		|| binary.little_endian_u32(header[24..28]) != 1 || active > 1 || width == 0
		|| height == 0 || width > 8192 || height > 8192 || pitch < width * 4 || pitch > 8192 * 4
		|| buffer_size != pitch * height || surface_header_size + buffer_size * 2 > size {
		return error('invalid Vinix window surface')
	}
	return Mode{int(width), int(height), int(pitch), i64(surface_header_size + active * buffer_size), int(buffer_size), Channel{16, 255}, Channel{8, 255}, Channel{0, 255}}
}

fn read_surface_at(fd int, buffer &u8, count int, start i64) ! {
	mut offset := 0
	for offset < count {
		n := C.pread(fd, unsafe { buffer + offset }, uint(count - offset), start + offset)
		if n < 0 && unsafe { C.errno == C.EINTR } { continue }
		if n <= 0 { return error('could not read Vinix window surface') }
		offset += int(n)
	}
}

fn capture_surface(path string) ![]u8 {
	fd := C.open(&char(path.str), C.O_RDONLY | C.O_CLOEXEC | C.O_NOFOLLOW | C.O_NONBLOCK)
	if fd < 0 { return error('cannot open ${path}: ${os.posix_get_error_msg(unsafe { C.errno })}') }
	defer { C.close(fd) }
	mut info := C.stat{}
	if C.fstat(fd, &info) != 0 || (u32(info.st_mode) & u32(C.S_IFMT)) != u32(C.S_IFREG)
		|| info.st_size < surface_header_size || info.st_size > max_frame_bytes {
		return error('expected a regular Vinix window surface file')
	}
	mut header := [surface_header_size]u8{}
	for _ in 0 .. 4 {
		read_surface_at(fd, &header[0], header.len, 0)!
		mode := surface_mode(header[..], u64(info.st_size))!
		active := binary.little_endian_u32(header[28..32])
		sequence := binary.little_endian_u32(header[36..40])
		mut frame := []u8{len: mode.size}
		defer { unsafe { frame.free() } }
		read_surface_at(fd, frame.data, frame.len, mode.start)!
		// A producer may turn this buffer into its back buffer while we copy it.
		// Retry if it published a frame during the read.
		read_surface_at(fd, &header[0], header.len, 0)!
		if active == binary.little_endian_u32(header[28..32])
			&& sequence == binary.little_endian_u32(header[36..40]) {
			return framebuffer_png(frame, mode)
		}
	}
	return error('Vinix window surface changed during capture')
}
