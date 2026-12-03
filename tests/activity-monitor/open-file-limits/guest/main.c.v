// SPDX-License-Identifier: GPL-2.0-or-later
module main

import desktop.activityhistory
import desktop.activityproc
import os

#include <fcntl.h>
#include <sys/mman.h>
#include <sys/reboot.h>
#include <sys/resource.h>
#include <sys/wait.h>
#include <unistd.h>

struct C.rlimit {
	rlim_cur u64
	rlim_max u64
}

fn C.getrlimit(i32, &C.rlimit) i32
fn C.setrlimit(i32, &C.rlimit) i32
fn C.reboot(i32) i32
fn C.pipe(&i32) i32
fn C.getpagesize() i32
fn C.mmap(voidptr, usize, i32, i32, i32, i64) voidptr
fn C.mlock(voidptr, usize) i32
fn C.munlock(voidptr, usize) i32
fn C.munmap(voidptr, usize) i32
fn C.setgid(u32) i32
fn C.setuid(u32) i32
fn C.waitpid(i32, &i32, i32) i32

const serial_device = $if arm64 { c'/dev/console' } $else { c'/dev/com1' }
const memlock_limit = C.rlimit{rlim_cur: 64 * 1024, rlim_max: 128 * 1024}
const address_limit = C.rlimit{rlim_cur: 512 * 1024 * 1024, rlim_max: 1024 * 1024 * 1024}
const unlimited_limit = C.rlimit{rlim_cur: max_u64, rlim_max: max_u64}

fn report(line string) {
	fd := C.open(serial_device, C.O_WRONLY | C.O_CLOEXEC, 0)
	text := line + '\n'
	C.write(if fd >= 0 { fd } else { 1 }, text.str, u32(text.len))
	if fd >= 0 { C.close(fd) }
}

fn accounting_id(root string) !u64 {
	status := os.read_file(root + '/status')!
	id := activityhistory.field(status, 'VinixAccountingId') or {
		return error('missing accounting identity for ${root}')
	}
	if id == 0 { return error('zero accounting identity for ${root}') }
	return id
}

fn check_proc(root string, soft u64, hard u64) !u64 {
	id := accounting_id(root)!
	text := os.read_file(root + '/limits')!
	limits := activityproc.process_limits(text).open_files or { return error('invalid limits for ${root}') }
	expected := proc_limit(C.rlimit{rlim_cur: soft, rlim_max: hard})
	if limits != expected { return error('unexpected limits for ${root}: ${limits}') }
	if accounting_id(root)! != id { return error('changed accounting identity for ${root}') }
	return id
}

fn proc_limit(raw C.rlimit) activityproc.ResourceLimits {
	return activityproc.ResourceLimits{
		soft: if raw.rlim_cur == max_u64 { activityproc.ResourceLimit{unlimited: true} } else {
			activityproc.ResourceLimit{value: raw.rlim_cur}
		}
		hard: if raw.rlim_max == max_u64 { activityproc.ResourceLimit{unlimited: true} } else {
			activityproc.ResourceLimit{value: raw.rlim_max}
		}
	}
}

fn check_memory_proc(root string, expected_memlock C.rlimit, expected_address C.rlimit, locked u64) !u64 {
	id := accounting_id(root)!
	status := os.read_file(root + '/status')!
	limits := activityproc.process_limits(os.read_file(root + '/limits')!)
	memlock := limits.locked_memory or { return error('missing locked-memory limit for ${root}') }
	address := limits.address_space or { return error('missing address-space limit for ${root}') }
	used := activityproc.locked_memory_bytes(status) or { return error('missing locked memory for ${root}') }
	if memlock != proc_limit(expected_memlock) || address != proc_limit(expected_address) || used != locked {
		return error('unexpected memory snapshot for ${root}: ${memlock}, ${address}, ${used}')
	}
	if accounting_id(root)! != id { return error('changed memory accounting identity for ${root}') }
	return id
}

fn check_memory_syscalls(expected_memlock C.rlimit, expected_address C.rlimit) ! {
	mut actual := C.rlimit{}
	if C.getrlimit(C.RLIMIT_MEMLOCK, &actual) != 0 || proc_limit(actual) != proc_limit(expected_memlock) {
		return error('getrlimit returned unexpected locked-memory limits')
	}
	if C.getrlimit(C.RLIMIT_AS, &actual) != 0 || proc_limit(actual) != proc_limit(expected_address) {
		return error('getrlimit returned unexpected address-space limits')
	}
}

fn check_getrlimit(soft u64, hard u64) ! {
	mut actual := C.rlimit{}
	if C.getrlimit(C.RLIMIT_NOFILE, &actual) != 0 || actual.rlim_cur != soft || actual.rlim_max != hard {
		return error('getrlimit returned unexpected open-file limits')
	}
}

fn run_child(parent_id u64, ready i32, release i32) ! {
	if C.setgid(1000) != 0 || C.setuid(1000) != 0 { return error('ordinary identity') }
	check_getrlimit(96, 192)!
	root := '/proc/${os.getpid()}'
	if check_proc(root, 96, 192)! == parent_id {
		return error('child shares parent accounting identity')
	}
	check_memory_syscalls(memlock_limit, address_limit)!
	child_id := check_memory_proc(root, memlock_limit, address_limit, 0)!
	if child_id == parent_id { return error('child memory accounting ID aliases parent') }
	page := usize(C.getpagesize())
	mapping := C.mmap(unsafe { nil }, page, C.PROT_READ | C.PROT_WRITE, C.MAP_PRIVATE | C.MAP_ANONYMOUS, -1, 0)
	if mapping == voidptr(-1) { return error('map the page to lock') }
	defer { C.munmap(mapping, page) }
	if C.mlock(mapping, page) != 0 { return error('lock a page as UID 1000') }
	if check_memory_proc(root, memlock_limit, address_limit, u64(page))! != child_id {
		return error('child identity changed after locking memory')
	}
	if C.munlock(mapping, page) != 0 { return error('unlock the page as UID 1000') }
	if check_memory_proc(root, memlock_limit, address_limit, 0)! != child_id {
		return error('child identity changed after unlocking memory')
	}
	// Keep one page locked for the parent's observation once the child can
	// no longer open proc files under its zero descriptor limit.
	if C.mlock(mapping, page) != 0 { return error('relock the page for the parent') }
	zero := C.rlimit{}
	if C.setrlimit(C.RLIMIT_NOFILE, &zero) != 0 { return error('set child open-file limit to zero') }
	check_getrlimit(0, 0)!
	mut byte := u8(1)
	if C.write(ready, &byte, 1) != 1 || C.read(release, &byte, 1) != 1 {
		return error('zero-limit child synchronization')
	}
}

fn check_child(child i32, ready i32, release i32, parent_id u64) ! {
	mut byte := u8(0)
	if C.read(ready, &byte, 1) != 1 { return error('zero-limit child did not become ready') }
	report('HWTEST CASE root and UID 1000 matched finite RLIMIT_NOFILE values to proc and accounting identity')
	if check_proc('/proc/${child}', 0, 0)! == parent_id { return error('parent identity in child status') }
	if check_memory_proc('/proc/${child}', memlock_limit, address_limit, u64(C.getpagesize()))! == parent_id {
		return error('parent identity in live child memory status')
	}
	if C.write(release, &byte, 1) != 1 { return error('zero-limit child release') }
	report('HWTEST CASE parent observed a stable zero soft and hard limit on its live child')
}

fn run() ! {
	check_getrlimit(1024, 1048576)!
	root := '/proc/${os.getpid()}'
	parent_id := check_proc(root, 1024, 1048576)!
	check_memory_syscalls(unlimited_limit, unlimited_limit)!
	if check_memory_proc(root, unlimited_limit, unlimited_limit, 0)! != parent_id {
		return error('root memory accounting differs from file limits')
	}
	if C.setrlimit(C.RLIMIT_MEMLOCK, &memlock_limit) != 0 || C.setrlimit(C.RLIMIT_AS, &address_limit) != 0 {
		return error('set fixture memory limits')
	}
	check_memory_syscalls(memlock_limit, address_limit)!
	if check_memory_proc(root, memlock_limit, address_limit, 0)! != parent_id {
		return error('changed root memory accounting identity')
	}
	finite := C.rlimit{rlim_cur: 96, rlim_max: 192}
	if C.setrlimit(C.RLIMIT_NOFILE, &finite) != 0 { return error('set fixture open-file limits') }
	check_getrlimit(96, 192)!
	if check_proc(root, 96, 192)! != parent_id { return error('changed parent accounting identity') }
	mut ready := [2]i32{}
	mut release := [2]i32{}
	if C.pipe(&ready[0]) != 0 || C.pipe(&release[0]) != 0 { return error('fixture pipes') }
	child := i32(C.fork())
	if child < 0 { return error('could not fork ordinary reader') }
	if child == 0 {
		C.close(ready[0])
		C.close(release[1])
		run_child(parent_id, ready[1], release[0]) or {
			report('HWTEST FAIL open-file-limits: ${err}')
			exit(1)
		}
		exit(0)
	}
	C.close(ready[1])
	C.close(release[0])
	result := check_child(child, ready[0], release[1], parent_id)
	C.close(ready[0])
	C.close(release[1])
	mut status := i32(0)
	waited := C.waitpid(child, &status, 0)
	result!
	if waited != child || status != 0 { return error('ordinary read failed') }
	report('HWTEST CASE root and UID 1000 verified memory limits and the UID 1000 locked page returned to zero')
}

fn main() {
	report('HWTEST START open-file-limits')
	run() or {
		report('HWTEST FAIL open-file-limits: ${err}')
		C.reboot(C.RB_POWER_OFF)
		exit(1)
	}
	report('HWTEST PASS open-file-limits')
	C.reboot(C.RB_POWER_OFF)
}
