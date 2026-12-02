// SPDX-License-Identifier: GPL-2.0-or-later
module main

import compress.zlib
import desktop.fbdevabi
import encoding.binary
import hash.crc32
import os

#include <errno.h>
#include <fcntl.h>
#include <sys/ioctl.h>
#include <unistd.h>

fn C.ioctl(i32, u64, ...voidptr) i32

const usage = 'Usage: vinix-screenshot [--surface PATH] OUTPUT.png'
const max_frame_bytes = 128 * 1024 * 1024

struct Mode {
	width  int
	height int
	pitch  int
	start  i64
	size   int
	red    int
	green  int
	blue   int
}

fn framebuffer_mode(var fbdevabi.Variable, fix fbdevabi.Fixed) !Mode {
	if fix.typ != 0 || fix.visual != 2 || var.bits_per_pixel != 32 {
		return error('expected a packed 32-bit true-color framebuffer')
	}
	for channel in [var.red, var.green, var.blue]! {
		if channel.length != 8 || channel.offset > 24 || channel.offset % 8 != 0
			|| channel.msb_right != 0 {
			return error('unsupported framebuffer color layout')
		}
	}
	if var.red.offset == var.green.offset || var.red.offset == var.blue.offset
		|| var.green.offset == var.blue.offset {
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
	return Mode{int(width), int(height), int(pitch), i64(start), int(size), int(var.red.offset / 8), int(var.green.offset / 8), int(var.blue.offset / 8)}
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
			pixel := y * mode.pitch + x * 4
			target := y * row_size + 1 + x * 3
			rows[target] = frame[pixel + mode.red]
			rows[target + 1] = frame[pixel + mode.green]
			rows[target + 2] = frame[pixel + mode.blue]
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
		// Vinix does not support positioned I/O on character devices. Read from
		// the start of the device and skip pixels outside the visible viewport.
		mut frame := []u8{len: int(mode.start) + mode.size}
		defer { unsafe { frame.free() } }
		mut offset := 0
		for offset < frame.len {
			n := C.read(fd, unsafe { &frame[offset] }, u32(frame.len - offset))
			if n < 0 && unsafe { C.errno == C.EINTR } { continue }
			if n < 0 {
				return error('cannot read /dev/fb0: ${os.posix_get_error_msg(unsafe { C.errno })}')
			}
			if n == 0 { return error('short read from /dev/fb0') }
			offset += int(n)
		}
		return framebuffer_png(frame[int(mode.start)..], mode)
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
