// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

#include <sys/reboot.h>
#include <sys/wait.h>
#include <unistd.h>

fn C.reboot(int) int
fn C.fork() int
fn C.execv(&char, &&char) int
fn C.waitpid(int, &int, int) int
fn C._exit(int)

fn main() {
	println('HWTEST START ruby-runtime')
	child := C.fork()
	if child == 0 {
		argv := [c'/usr/bin/ruby', c'/root/ruby-smoke.rb', unsafe { nil }]!
		C.execv(argv[0], unsafe { &argv[0] })
		C._exit(127)
	}
	mut status := 0
	if child > 0 && C.waitpid(child, &status, 0) == child && status == 0 {
		println('HWTEST PASS ruby-runtime')
	} else {
		println('HWTEST FAIL ruby-runtime: Ruby wait status ${status}')
	}
	C.reboot(0x4321fedc)
}
