// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import os
import time

#include <errno.h>
#include <sys/wait.h>
#include <unistd.h>

fn C.pread(i32, voidptr, u64, i64) i64
fn C.pwrite(i32, voidptr, u64, i64) i64
fn C.fsync(i32) i32
fn C.setuid(u32) i32
fn C.execv(&char, &&char) i32

const round_sector_offset = i64(512)

fn checked(ok bool, step string) {
	if !ok { panic('HWTEST FAIL reload ${step} (errno ${C.errno})') }
}

fn load(fd int, flags u64) i64 {
	return unsafe { C.syscall(294, i32(fd), i32(-1), u64(0), voidptr(0), flags) }
}

fn execute() i64 {
	return unsafe { C.syscall(142, u32(0xfee1dead), u32(0x28121969), u32(0x45584543), voidptr(0)) }
}

fn check_cpu_dispatch() {
	for number in u32(0) .. u32(4) {
		mask := u64(1) << number
		checked(unsafe { C.syscall(122, i32(0), u64(8), &mask) } == 0, 'set CPU affinity')
		mut actual := u32(0)
		for attempt in 0 .. 100 {
			checked(unsafe { C.syscall(168, &actual, voidptr(0), voidptr(0)) } == 0, 'get CPU')
			if actual == number { break }
			checked(attempt < 99, 'run on requested CPU')
			time.sleep(10 * time.millisecond)
		}
	}
}

fn reload(mut console os.File) {
	mut state := os.open_file('/dev/vda', 'r+') or { panic(err) }
	mut sector := [512]u8{}
	checked(C.pread(i32(state.fd), &sector[0], sector.len, round_sector_offset) == sector.len,
		'read persistent round')
	round := int(sector[0]) - int(`0`)
	checked(round >= 0 && round <= 2, 'valid round')
	boot_id := (os.read_file('/proc/sys/kernel/random/boot_id') or { panic(err) }).trim_space()
	checked(boot_id.len == 36, 'valid boot identity')
	epoch := time.now().unix()
	if round > 0 {
		previous := unsafe { tos(&sector[1], 36) }
		checked(previous != boot_id, 'new boot identity')
		mut previous_epoch := i64(0)
		unsafe { C.memcpy(&previous_epoch, &sector[40], sizeof(i64)) }
		checked(epoch >= previous_epoch, 'real-time clock preserved')
	}
	cpus := os.read_file('/sys/devices/system/cpu/online') or { panic(err) }
	checked(cpus.trim_space() == '0-3', 'four CPUs online')
	check_cpu_dispatch()
	if round == 0 {
		console.writeln('HWTEST START reload') or { panic(err) }
		checked(execute() == -1 && C.errno == C.ENOENT, 'no staged kernel')
		child := C.fork()
		checked(child >= 0, 'fork permission check')
		if child == 0 {
			C._exit(if C.setuid(65534) == 0 && load(-1, 1) == -1 && C.errno == C.EPERM
				&& execute() == -1 && C.errno == C.EPERM { 0 } else { 1 })
		}
		mut status := i32(0)
		checked(C.waitpid(child, &status, 0) == child && status == 0, 'unprivileged denied')

		os.write_file('/tmp/invalid-elf', 'x'.repeat(128)) or { panic(err) }
		mut invalid := os.open('/tmp/invalid-elf') or { panic(err) }
		checked(load(invalid.fd, 4) == -1 && C.errno == C.ENOEXEC, 'reject invalid ELF')
		mut replacement := os.open('/boot/replacement.elf') or { panic(err) }
		checked(load(replacement.fd, 4) == 0, 'load replacement')
		checked(load(invalid.fd, 4) == -1 && C.errno == C.ENOEXEC, 'reject invalid replacement of staged image')
		checked(load(replacement.fd, 4) == 0, 'replace staged image in the second arena')
		checked(load(replacement.fd, 4) == 0, 'reuse the released first arena')
		checked(load(-1, 1) == 0, 'unload')
		checked(execute() == -1 && C.errno == C.ENOENT, 'execute after unload')
		replacement.close()
		invalid.close()
		console.writeln('WARMBOOT TEST permissions, invalid ELF, unload and empty execute passed') or { panic(err) }
		console.writeln('WARMBOOT TEST staged replacement and arena reuse passed') or { panic(err) }
	} else {
		console.writeln('WARMBOOT TEST replacement on all four CPUs, round ${round}') or { panic(err) }
	}
	if round == 2 {
		console.writeln('HWTEST PASS reload') or { panic(err) }
		return
	}
	sector[0]++
	unsafe {
		C.memcpy(&sector[1], boot_id.str, 36)
		C.memcpy(&sector[40], &epoch, sizeof(i64))
	}
	checked(C.pwrite(i32(state.fd), &sector[0], sector.len, round_sector_offset) == sector.len,
		'write persistent round')
	checked(C.fsync(i32(state.fd)) == 0, 'flush persistent round')
	state.close()
	// Load the image through the same command that an SSH administrator runs.
	args := [charptr(c'vinix-kernel-reload'), charptr(c'/boot/replacement.elf'), charptr(0)]!
	checked(C.execv(c'/bin/vinix-kernel-reload', &args[0]) == 0, 'execute reload command')
}

fn main() {
	mut console := os.open_file('/dev/console', 'w') or { panic(err) }
	scenario := (os.read_file('/etc/hwtest-scenario') or { panic(err) }).trim_space()
	if scenario == 'reload' {
		reload(mut console)
	} else {
		console.writeln('HWTEST START ${scenario}') or { panic(err) }
		console.writeln('HWTEST PASS ${scenario}') or { panic(err) }
	}
	console.close()
	for {
		time.sleep(time.second)
	}
}
