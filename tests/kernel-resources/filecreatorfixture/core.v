// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module filecreatorfixture

#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

fn C.open(&char, i32, ...) i32
fn C.close(i32) i32
fn C.pread(i32, voidptr, usize, i64) isize
fn C.write(i32, voidptr, usize) isize
fn C.fork() i32
fn C.waitpid(i32, &i32, i32) i32
fn C.mkdir(&char, u32) i32
fn C.mount(&char, &char, &char, usize, voidptr) i32
fn C.unlink(&char) i32
fn C._exit(i32)
fn C.__errno_location() &i32
fn C.strstr(&char, &char) &char
fn C.strtoull(&char, voidptr, i32) u64
fn C.snprintf(&char, usize, &char, ...) i32
fn C.printf(&char, ...) i32
fn C.puts(&char) i32
fn C.fflush(voidptr) i32
fn C.sleep(u32) u32
fn C.pause() i32
fn C.sysconf(i32) isize

const files = 4608
const files_per_directory = 64

struct Sample {
	accounts u64
	storage  u64
	denied   u64
}

fn counter(buffer &char, label &char, label_length int) u64 {
	text := C.strstr(buffer, label)
	return if text == unsafe { nil } {
		~u64(0)
	} else {
		C.strtoull(unsafe { text + label_length }, unsafe { nil }, 10)
	}
}

fn sample(fd i32, phase &char, count int, failure i32) ?Sample {
	mut text := [4096]char{}
	if unsafe { C.pread(fd, &text[0], text.len - 1, 0) } <= 0 { return none }
	accounts := counter(unsafe { &text[0] }, c'Accounts: ', 10)
	storage := counter(unsafe { &text[0] }, c'AccountStorage: ', 16)
	denied := counter(unsafe { &text[0] }, c'Denied.accounts: ', 17)
	if accounts == ~u64(0) || storage == ~u64(0) || denied == ~u64(0) { return none }
	C.printf(c'FILE CREATORS: %s files=%d accounts=%lu storage=%lu denied_accounts=%lu errno=%d\n',
		phase, count, accounts, storage, denied, failure)
	C.fflush(unsafe { nil })
	return Sample{accounts, storage, denied}
}

fn create_file(path &char) bool {
	fd := C.open(path, C.O_WRONLY | C.O_CREAT | C.O_EXCL, 0o600)
	if fd < 0 { return false }
	written := unsafe { C.write(fd, voidptr(c'x'), 1) }
	return C.close(fd) == 0 && written == 1
}

fn exercise() bool {
	fd := C.open(c'/proc/kernel-resources', C.O_RDONLY)
	if fd < 0 { return false }
	defer { C.close(fd) }
	mut path := [64]char{}
	for i in 0 .. files / files_per_directory {
		unsafe { C.snprintf(&path[0], path.len, c'/tmp/creators-%d', i) }
		if unsafe { C.mkdir(&path[0], 0o700) } != 0 { return false }
	}
	before := sample(fd, c'before', 0, 0) or { return false }
	if before.storage == 0 { return false }
	for i in 0 .. files {
		unsafe { C.snprintf(&path[0], path.len, c'/tmp/creators-%d/file-%d', i / files_per_directory, i) }
		child := C.fork()
		if child == 0 { C._exit(if create_file(unsafe { &path[0] }) { 0 } else { 1 }) }
		if child < 0 {
			failure := unsafe { *C.__errno_location() }
			sample(fd, c'fork failed', i, failure) or {}
			return false
		}
		mut status := i32(0)
		if C.waitpid(child, &status, 0) != child || status != 0 { return false }
		if (i + 1) % 512 == 0 { sample(fd, c'progress', i + 1, 0) or { return false } }
	}
	retained := sample(fd, c'retained', files, 0) or { return false }
	if retained.accounts < before.accounts + files || retained.storage <= before.storage
		|| retained.storage > 512 * 1024 || retained.denied != before.denied {
		return false
	}
	for i in 0 .. files {
		unsafe { C.snprintf(&path[0], path.len, c'/tmp/creators-%d/file-%d', i / files_per_directory, i) }
		if unsafe { C.unlink(&path[0]) } != 0 { return false }
	}
	C.sleep(6)
	// Trigger the file retirement queue after its grace period.
	if !create_file(c'/tmp/creators-drain') || C.unlink(c'/tmp/creators-drain') != 0 {
		return false
	}
	after := sample(fd, c'reaped', files, 0) or { return false }
	page_size := C.sysconf(C._SC_PAGESIZE)
	if page_size <= 0 || after.accounts < before.accounts || after.accounts > before.accounts + 4 {
		return false
	}
	// Per-CPU dead stacks can keep an extra creator alive until a later exit.
	// Each extra creator can pin at most one page in this workload's directory.
	return after.storage <= before.storage + (after.accounts - before.accounts) * u64(page_size)
		&& after.denied == before.denied
}

@[export: 'main']
pub fn run() i32 {
	if C.mount(c'proc', c'/proc', c'proc', 0, unsafe { nil }) != 0 && unsafe { *C.__errno_location() } != C.EBUSY {
		C.puts(c'FILE CREATORS: FAIL mounting proc')
		return 1
	}
	C.puts(if exercise() { c'FILE CREATORS: PASS' } else { c'FILE CREATORS: FAIL' })
	C.fflush(unsafe { nil })
	for { C.pause() }
	return 1
}
