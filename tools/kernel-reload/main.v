// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import os

#include <errno.h>
#include <unistd.h>
#include <linux/kexec.h>
#include <linux/reboot.h>
#include <sys/syscall.h>

const usage = 'Usage: vinix-kernel-reload [--load] ELF | --execute | --unload'

fn load(path string) ! {
	mut image := os.open(path)!
	defer { image.close() }
	result := unsafe {
		C.syscall(C.SYS_kexec_file_load, i32(image.fd), i32(-1), u64(0), voidptr(0),
			u64(C.KEXEC_FILE_NO_INITRAMFS))
	}
	if result != 0 {
		return error('load ${path}: ${os.posix_get_error_msg(C.errno)}')
	}
}

fn execute() ! {
	result := unsafe {
		C.syscall(C.SYS_reboot, u32(C.LINUX_REBOOT_MAGIC1), u32(C.LINUX_REBOOT_MAGIC2),
			u32(C.LINUX_REBOOT_CMD_KEXEC), voidptr(0))
	}
	if result != 0 {
		return error('execute: ${os.posix_get_error_msg(C.errno)}')
	}
}

fn run(args []string) ! {
	if args.len == 1 && args[0] == '--execute' {
		execute()!
	} else if args.len == 1 && args[0] == '--unload' {
		result := unsafe {
			C.syscall(C.SYS_kexec_file_load, i32(-1), i32(-1), u64(0), voidptr(0),
				u64(C.KEXEC_FILE_UNLOAD))
		}
		if result != 0 {
			return error('unload: ${os.posix_get_error_msg(C.errno)}')
		}
	} else if args.len == 2 && args[0] == '--load' {
		load(args[1])!
		println('Kernel staged')
	} else if args.len == 1 && !args[0].starts_with('-') {
		load(args[0])!
		println('Kernel staged. Starting the replacement now.')
		execute()!
	} else {
		return error(usage)
	}
}

fn main() {
	if os.args.len == 2 && os.args[1] == '--help' {
		println(usage)
		return
	}
	run(os.args[1..]) or {
		eprintln(err.msg())
		exit(1)
	}
}
