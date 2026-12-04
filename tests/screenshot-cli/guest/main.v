// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.fbdevabi
import os
import screenshotcore
import time

#include <fcntl.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <unistd.h>

fn C.ioctl(i32, u64, ...voidptr) i32
fn C.mmap(voidptr, uint, int, int, int, i64) voidptr
fn C.munmap(voidptr, uint) int

const bottom_right = [u8(77), 153, 231]!

fn mark_last_pixel() !(int, int) {
	fd := C.open(c'/dev/fb0', C.O_RDWR)
	if fd < 0 { return error('cannot open the test framebuffer') }
	defer { C.close(fd) }
	mut var := fbdevabi.Variable{}
	mut fix := fbdevabi.Fixed{}
	if C.ioctl(fd, 0x4600, voidptr(&var)) != 0 || C.ioctl(fd, 0x4602, voidptr(&fix)) != 0 {
		return error('cannot query the test framebuffer')
	}
	if var.bits_per_pixel != 32 || var.red.length != 8 || var.green.length != 8
		|| var.blue.length != 8 || var.xres == 0 || var.yres == 0 {
		return error('the test framebuffer requires an 8-bit RGB layout')
	}
	x := u64(var.xoffset) + var.xres - 1
	y := u64(var.yoffset) + var.yres - 1
	offset := y * fix.line_length + x * 4
	if offset + 4 > fix.smem_len { return error('the test pixel lies outside the framebuffer') }
	length := uint(fix.smem_len)
	base := C.mmap(unsafe { nil }, length, C.PROT_READ | C.PROT_WRITE, C.MAP_SHARED, fd, 0)
	if base == voidptr(-1) { return error('cannot map the test framebuffer') }
	defer { C.munmap(base, length) }
	pixel := u32(bottom_right[0]) << var.red.offset | u32(bottom_right[1]) << var.green.offset |
		u32(bottom_right[2]) << var.blue.offset
	unsafe { *(&u32(&u8(base) + offset)) = pixel }
	return int(var.xres), int(var.yres)
}

fn screenshot(path string) int {
	mut process := os.new_process('/bin/vinix-screenshot')
	defer { process.close() }
	process.set_args([path])
	process.run()
	process.wait()
	return process.code
}

fn verify() ! {
	width, height := mark_last_pixel()!
	path := '/tmp/current.png'
	if screenshot(path) != 0 { return error('capture failed') }
	bytes := os.read_bytes(path)!
	image := screenshotcore.png(bytes)!
	if image.width != width || image.height != height || image.pixels[image.pixels.len - 3..] != bottom_right[..] {
		return error('the PNG did not capture the entire framebuffer')
	}
	if (os.stat(path)!.mode & 0o777) != 0o600 { return error('PNG is not private') }
	if screenshot(path) != 1 || os.read_bytes(path)! != bytes {
		return error('the CLI overwrote a previous capture')
	}
}

fn main() {
	verify() or {
		println('SCREENSHOT CLI FAIL: ${err}')
		for { time.sleep(time.second) }
	}
	println('SCREENSHOT CLI PASS')
	for { time.sleep(time.second) }
}
