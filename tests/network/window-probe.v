// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import net
import os
import time

$if window_receiver_init ? {
	#include <sys/reboot.h>
}

fn C.reboot(int) int

const size = 4 * 1024 * 1024
const port = 55131

fn serve() ! {
	mut listener := net.listen_tcp(.ip, '127.0.0.1:${port}')!
	defer { listener.close() or {} }
	payload := []u8{len: size, init: 77}
	println('WINDOW-SERVER READY')
	for _ in 0 .. 2 {
		mut connection := listener.accept()!
		connection.write(payload)!
		connection.close()!
	}
}

fn download() ! {
	for _ in 0 .. 20 {
		mut connection := net.dial_tcp('10.0.2.2:${port}') or {
			time.sleep(500 * time.millisecond)
			continue
		}
		connection.set_read_timeout(20 * time.second)
		start := time.new_stopwatch()
		mut received := 0
		mut chunk := []u8{len: 65536}
		for received < size {
			count := connection.read(mut chunk)!
			if count <= 0 { return error('short transfer at ${received}') }
			received += count
		}
		elapsed := start.elapsed()
		connection.close()!
		println('WINDOW-PROBE PASS ${received} bytes ${elapsed.milliseconds()} ms')
		return
	}
	return error('connection timed out')
}

fn main() {
	$if window_receiver_init ? {
		if os.getpid() != 1 {
			eprintln('Run the receiver as PID 1 in a disposable Vinix guest.')
			exit(2)
		}
		download() or { eprintln('WINDOW-PROBE FAIL ${err}') }
		C.reboot(0x4321fedc)
		for { time.sleep(time.second) }
	} $else {
		serve() or { panic(err) }
	}
}
