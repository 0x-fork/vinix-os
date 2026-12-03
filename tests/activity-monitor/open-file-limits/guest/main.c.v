// SPDX-License-Identifier: GPL-2.0-or-later
module main

import desktop.activityhistory
import desktop.activityproc
import os

#include <fcntl.h>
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
fn C.setgid(u32) i32
fn C.setuid(u32) i32
fn C.waitpid(i32, &i32, i32) i32

const serial_device = $if arm64 { c'/dev/console' } $else { c'/dev/com1' }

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
	limits := activityproc.open_file_limits(text) or { return error('invalid limits for ${root}') }
	expected := activityproc.OpenFileLimits{
		soft: activityproc.OpenFileLimit{value: soft}
		hard: activityproc.OpenFileLimit{value: hard}
	}
	if limits != expected { return error('unexpected limits for ${root}: ${limits}') }
	if accounting_id(root)! != id { return error('changed accounting identity for ${root}') }
	return id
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
	if check_proc('/proc/${os.getpid()}', 96, 192)! == parent_id {
		return error('child shares parent accounting identity')
	}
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
	if C.write(release, &byte, 1) != 1 { return error('zero-limit child release') }
	report('HWTEST CASE parent observed a stable zero soft and hard limit on its live child')
}

fn run() ! {
	check_getrlimit(1024, 1048576)!
	root := '/proc/${os.getpid()}'
	parent_id := check_proc(root, 1024, 1048576)!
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
