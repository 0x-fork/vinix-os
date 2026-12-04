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
		return error('${args.join(' ')} wait status ${status}')
	}
}

fn runtime() ! {
	checked_command(['/usr/bin/run-x86-64', '--direct', '/usr/share/vinix/x86-translation-smoke'])!
	checked_command(['/usr/bin/run-x86-64', 'busybox', 'echo', 'DYNAMIC-X86_64-PASS'])!
	checked_command(['/usr/bin/run-x86-32', 'busybox', 'echo', 'DYNAMIC-I386-PASS'])!
}

fn main() {
	println('HWTEST START qemu-user-translation')
	runtime() or {
		println('HWTEST FAIL qemu-user-translation: ${err}')
		C.reboot(0x4321fedc)
		return
	}
	println('HWTEST PASS qemu-user-translation')
	C.reboot(0x4321fedc)
}
