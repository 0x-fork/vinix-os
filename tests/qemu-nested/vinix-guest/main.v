// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import os

#include <sys/reboot.h>
#include <sys/wait.h>
#include <unistd.h>

fn C.reboot(int) int
fn C.fork() int
fn C.execv(&char, &&char) int
fn C.waitpid(int, &int, int) int
fn C._exit(int)

fn checked_command(args []string) ! {
	mut argv := []&char{len: args.len + 1}
	for index, arg in args { argv[index] = &char(arg.str) }
	argv[args.len] = unsafe { nil }
	child := C.fork()
	if child == 0 {
		C.execv(argv[0], unsafe { &argv[0] })
		C._exit(127)
	}
	mut status := 0
	if child <= 0 || C.waitpid(child, &status, 0) != child || status != 0 {
		return error('${args[0]} ${args[1]} wait status ${status}')
	}
}

fn runtime() ! {
	os.mkdir_all('/tmp')!
	disk := '/tmp/qemu-runtime.qcow2'
	checked_command(['/usr/bin/qemu-system-aarch64', '--version'])!
	checked_command(['/usr/bin/qemu-img', '--version'])!
	checked_command(['/usr/bin/qemu-img', 'create', '-f', 'qcow2', disk, '2M'])!
	checked_command(['/usr/bin/qemu-img', 'check', '-f', 'qcow2', disk])!
}

fn main() {
	println('HWTEST START qemu-native-runtime')
	runtime() or {
		println('HWTEST FAIL qemu-native-runtime: ${err}')
		C.reboot(0x4321fedc)
		return
	}
	println('HWTEST PASS qemu-native-runtime')
	C.reboot(0x4321fedc)
}
