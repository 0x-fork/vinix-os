// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

#include <sys/reboot.h>
#include <sys/wait.h>
#include <stdlib.h>
#include <unistd.h>

fn C.reboot(int) int
fn C.fork() int
fn C.execv(&char, &&char) int
fn C.waitpid(int, &int, int) int
fn C._exit(int)
fn C.setenv(&char, &char, int) int

fn main() {
	println('HWTEST START java-runtime')
	child := C.fork()
	if child == 0 {
		// PID 1 runs this existing smoke in a disposable guest. HotSpot's
		// executable heap needs Vinix's explicit root compatibility request.
		if C.setenv(c'VINIX_ALLOW_WX', c'1', 1) != 0 { C._exit(126) }
		argv := [c'/bin/sh', c'/root/java-smoke.sh', unsafe { nil }]!
		C.execv(argv[0], unsafe { &argv[0] })
		C._exit(127)
	}
	mut status := 0
	if child > 0 && C.waitpid(child, &status, 0) == child && status == 0 {
		println('HWTEST PASS java-runtime')
	} else {
		println('HWTEST FAIL java-runtime: Java wait status ${status}')
	}
	C.reboot(0x4321fedc)
}
