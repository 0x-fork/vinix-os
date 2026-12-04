// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import compress.zlib
import desktop.fbdevabi
import encoding.binary
import hash.crc32
import os

#include <errno.h>
#include <fcntl.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <unistd.h>

fn C.ioctl(i32, u64, ...voidptr) i32
fn C.mmap(voidptr, uint, int, int, int, i64) voidptr
fn C.munmap(voidptr, uint) int

const usage = 'Usage: vinix-screenshot [--surface PATH] OUTPUT.png'
const max_frame_bytes = 128 * 1024 * 1024

struct Mode {
	width  int
	height int
	pitch  int
	start  i64
	size   int
	red    Channel
	green  Channel
	blue   Channel
}

struct Channel {
	shift u32
	max   u32
}

fn framebuffer_channel(field fbdevabi.Bitfield) !Channel {
	if field.length == 0 || u64(field.offset) + field.length > 32 || field.msb_right != 0 {
		return error('unsupported framebuffer color layout')
	}
	return Channel{field.offset, u32((u64(1) << field.length) - 1)}
}

@[inline]
fn (channel Channel) to_byte(pixel u32) u8 {
	value := (pixel >> channel.shift) & channel.max
	if channel.max == 255 { return u8(value) }
	return u8((u64(value) * 255 + u64(channel.max) / 2) / channel.max)
}

fn framebuffer_mode(var fbdevabi.Variable, fix fbdevabi.Fixed) !Mode {
	if fix.typ != 0 || fix.visual != 2 || var.bits_per_pixel != 32 {
		return error('expected a packed 32-bit true-color framebuffer')
	}
	red := framebuffer_channel(var.red)!
	green := framebuffer_channel(var.green)!
	blue := framebuffer_channel(var.blue)!
	red_mask := red.max << red.shift
	green_mask := green.max << green.shift
	blue_mask := blue.max << blue.shift
	if red_mask & green_mask != 0 || red_mask & blue_mask != 0 || green_mask & blue_mask != 0 {
		return error('overlapping framebuffer color channels')
	}

	width := u64(var.xres)
	height := u64(var.yres)
	pitch := u64(fix.line_length)
	left := u64(var.xoffset) * 4
	if width == 0 || height == 0 || width > 16384 || height > 16384 || left + width * 4 > pitch {
		return error('invalid framebuffer geometry')
	}
	start := u64(var.yoffset) * pitch + left
	size := (height - 1) * pitch + width * 4
	if start > fix.smem_len || size > u64(fix.smem_len) - start {
		return error('visible frame exceeds framebuffer memory')
	}
	if start + size > max_frame_bytes {
		return error('framebuffer exceeds the capture size limit')
	}
	return Mode{int(width), int(height), int(pitch), i64(start), int(size), red, green, blue}
}

fn append_png_chunk(mut png []u8, kind string, payload []u8) {
	mut field := [4]u8{}
	binary.big_endian_put_u32(mut field[..], u32(payload.len))
	png << field[..]
	start := png.len
	for ch in kind { png << ch }
	png << payload
	binary.big_endian_put_u32(mut field[..], crc32.sum(png[start..]))
	png << field[..]
}

// The framebuffer uses little-endian packed pixels. PNG stores each row as
// RGB bytes with a leading filter byte of zero.
fn framebuffer_png(frame []u8, mode Mode) ![]u8 {
	row_size := 1 + mode.width * 3
	mut rows := []u8{len: row_size * mode.height}
	defer { unsafe { rows.free() } }
	for y in 0 .. mode.height {
		for x in 0 .. mode.width {
			pixel := binary.little_endian_u32_at(frame, y * mode.pitch + x * 4)
			target := y * row_size + 1 + x * 3
			rows[target] = mode.red.to_byte(pixel)
			rows[target + 1] = mode.green.to_byte(pixel)
			rows[target + 2] = mode.blue.to_byte(pixel)
		}
	}
	data := zlib.compress(rows)!
	defer { unsafe { data.free() } }
	mut header := [13]u8{init: 0}
	binary.big_endian_put_u32(mut header[..4], u32(mode.width))
	binary.big_endian_put_u32(mut header[4..8], u32(mode.height))
	header[8] = 8
	header[9] = 2 // RGB
	mut png := []u8{cap: 57 + data.len}
	for ch in '\x89PNG\r\n\x1a\n' { png << ch }
	append_png_chunk(mut png, 'IHDR', header[..])
	append_png_chunk(mut png, 'IDAT', data)
	append_png_chunk(mut png, 'IEND', [])
	return png
}

fn capture_screen() ![]u8 {
	$if linux {
		fd := C.open(c'/dev/fb0', C.O_RDONLY | C.O_CLOEXEC)
		if fd < 0 {
			return error('cannot open /dev/fb0: ${os.posix_get_error_msg(unsafe { C.errno })}')
		}
		defer { C.close(fd) }
		mut var := fbdevabi.Variable{}
		mut fix := fbdevabi.Fixed{}
		if C.ioctl(fd, 0x4600, voidptr(&var)) < 0 || C.ioctl(fd, 0x4602, voidptr(&fix)) < 0 {
			return error('cannot query /dev/fb0: ${os.posix_get_error_msg(unsafe { C.errno })}')
		}
		mode := framebuffer_mode(var, fix)!
		// Vinix reads byte streams on character devices from offset zero. Map the
		// display so large captures can copy every scanline exactly once.
		mapped_size := uint(mode.start + mode.size)
		mapping := C.mmap(unsafe { nil }, mapped_size, C.PROT_READ, C.MAP_SHARED, fd, 0)
		if mapping == voidptr(-1) {
			return error('cannot map /dev/fb0: ${os.posix_get_error_msg(unsafe { C.errno })}')
		}
		defer { C.munmap(mapping, mapped_size) }
		mut frame := []u8{len: mode.size}
		defer { unsafe { frame.free() } }
		unsafe { C.memcpy(frame.data, &u8(mapping) + mode.start, mode.size) }
		return framebuffer_png(frame, mode)
	} $else {
		return error('framebuffer capture requires Vinix or Linux fbdev')
	}
}

fn save_screenshot(path string, surface string) ! {
	png := if surface == '' { capture_screen()! } else { capture_surface(surface)! }
	defer { unsafe { png.free() } }
	// Screenshots can contain private information. Create a new private file.
	fd := C.open(&char(path.str), C.O_WRONLY | C.O_CREAT | C.O_EXCL | C.O_CLOEXEC, 0o600)
	if fd < 0 {
		return error('cannot create ${path}: ${os.posix_get_error_msg(unsafe { C.errno })}')
	}
	mut written := 0
	for written < png.len {
		n := C.write(fd, unsafe { &png[written] }, u32(png.len - written))
		if n < 0 && unsafe { C.errno == C.EINTR } { continue }
		if n <= 0 { break }
		written += n
	}
	if C.close(fd) != 0 || written != png.len {
		os.rm(path) or {}
		return error('cannot finish writing ${path}')
	}
}

fn main() {
	if os.args.len == 2 && os.args[1] in ['-h', '--help'] {
		println(usage)
		return
	}
	from_surface := os.args.len == 4 && os.args[1] == '--surface' && os.args[2] != ''
	if (!from_surface && os.args.len != 2) || !os.args.last().to_lower().ends_with('.png') {
		eprintln(usage)
		exit(2)
	}
	save_screenshot(os.args.last(), if from_surface { os.args[2] } else { '' }) or {
		eprintln('vinix-screenshot: ${err}')
		exit(1)
	}
}
