// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import os

#include <fcntl.h>
#include <poll.h>
#include <pty.h>
#include <sys/reboot.h>
#include <termios.h>
#include <unistd.h>

struct C.pollfd {
mut:
	fd      i32
	events  i16
	revents i16
}

struct C.termios {}

fn C.openpty(&i32, &i32, voidptr, voidptr, voidptr) i32
fn C.reboot(i32) i32
fn C.tcgetattr(i32, &C.termios) i32
fn C.cfmakeraw(&C.termios)
fn C.tcsetattr(i32, i32, &C.termios) i32
fn C.poll(&C.pollfd, uint, i32) i32

fn write_frame(slave i32, frame []u8) int {
	return int(C.write(slave, frame.data, frame.len))
}

fn wait_for_output(master i32, timeout i32) ! {
	mut descriptor := C.pollfd{ fd: master, events: C.POLLIN }
	if C.poll(&descriptor, 1, timeout) != 1 || descriptor.revents & i16(C.POLLIN) == 0 {
		return error('PTY master did not report the buffered output')
	}
}

fn check_output(nonblocking bool) ! {
	mut master := i32(-1)
	mut slave := i32(-1)
	if C.openpty(&master, &slave, unsafe { nil }, unsafe { nil }, unsafe { nil }) != 0 {
		return error('openpty failed')
	}
	defer {
		os.fd_close(master)
		os.fd_close(slave)
	}
	mut termios := C.termios{}
	if C.tcgetattr(slave, &termios) != 0 { return error('tcgetattr failed') }
	C.cfmakeraw(&termios)
	if C.tcsetattr(slave, C.TCSANOW, &termios) != 0 { return error('tcsetattr failed') }

	// One terminal frame exceeds the 16 KiB Vinix output queue.
	frame := []u8{len: 48 * 1024, init: u8(index % 251)}
	mut received := []u8{len: frame.len}
	mut length := frame.len
	if nonblocking {
		flags := C.fcntl(slave, C.F_GETFL, 0)
		if flags < 0 || C.fcntl(slave, C.F_SETFL, flags | C.O_NONBLOCK) < 0 {
			return error('could not set the PTY slave nonblocking')
		}
		length = write_frame(slave, frame)
		if length <= 0 || length >= frame.len { return error('expected a partial PTY write') }
	}
	writer := if nonblocking { none } else { ?thread int(spawn write_frame(slave, frame)) }
	mut offset := 0
	for offset < length {
		wait_for_output(master, if nonblocking { 0 } else { 1000 })!
		n := int(C.read(master, unsafe { &received[offset] }, length - offset))
		if n <= 0 { return error('PTY read made no progress') }
		offset += n
	}
	if thread_writer := writer {
		if thread_writer.wait() != length { return error('blocking PTY write was incomplete') }
	}
	if received[..length] != frame[..length] { return error('PTY output bytes differ') }
}

fn main() {
	println('HWTEST START pty-output')
	mut failed := false
	for nonblocking in [false, true] {
		label := if nonblocking { 'nonblocking' } else { 'blocking' }
		check_output(nonblocking) or {
			eprintln('HWTEST FAIL ${label} PTY output: ${err}')
			failed = true
			continue
		}
		println('PTY output ${label}: PASS')
	}
	if os.getpid() == 1 { C.reboot(C.RB_POWER_OFF) }
	if failed { exit(1) }
}
