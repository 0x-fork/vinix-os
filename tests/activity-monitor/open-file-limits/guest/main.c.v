// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.activityproc
import os

#include <fcntl.h>
#include <sched.h>
#include <sys/mman.h>
#include <sys/prctl.h>
#include <sys/reboot.h>
#include <sys/resource.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <unistd.h>

struct C.rlimit {
	rlim_cur u64
	rlim_max u64
}

struct FilterInstruction {
	code u16
	jt   u8
	jf   u8
	k    u32
}

struct FilterProgram {
	len    u16
	filter &FilterInstruction
}

fn C.getrlimit(i32, &C.rlimit) i32
fn C.setrlimit(i32, &C.rlimit) i32
fn C.setpriority(i32, u32, i32) i32
fn C.reboot(i32) i32
fn C.pipe(&i32) i32
fn C.getpagesize() i32
fn C.mmap(voidptr, usize, i32, i32, i32, i64) voidptr
fn C.mlock(voidptr, usize) i32
fn C.munlock(voidptr, usize) i32
fn C.munmap(voidptr, usize) i32
fn C.setgid(u32) i32
fn C.setuid(u32) i32
fn C.getppid() i32
fn C.waitpid(i32, &i32, i32) i32
fn C.prctl(i32, ...) i32
fn C.syscall(isize, ...) isize

const serial_device = $if arm64 { c'/dev/console' } $else { c'/dev/com1' }
const memlock_limit = C.rlimit{rlim_cur: 64 * 1024, rlim_max: 128 * 1024}
const address_limit = C.rlimit{rlim_cur: 512 * 1024 * 1024, rlim_max: 1024 * 1024 * 1024}
const unlimited_limit = C.rlimit{rlim_cur: max_u64, rlim_max: max_u64}
const disabled_security = activityproc.ProcessSecurity{no_new_privileges: false, seccomp_mode: .disabled, filter_count: 0}
const filtered_security = activityproc.ProcessSecurity{no_new_privileges: true, seccomp_mode: .filter, filter_count: 2}
const strict_security = activityproc.ProcessSecurity{no_new_privileges: true, seccomp_mode: .strict, filter_count: 0}
const ordinary_scheduling = activityproc.LeaderScheduling{policy: .batch, nice: 7}

fn report(line string) {
	fd := C.open(serial_device, C.O_WRONLY | C.O_CLOEXEC, 0)
	text := line + '\n'
	C.write(if fd >= 0 { fd } else { 1 }, text.str, u32(text.len))
	if fd >= 0 { C.close(fd) }
}

fn accounting_id(root string) !u64 {
	status := os.read_file(root + '/status')!
	id := activityproc.process_status(status).accounting_id or {
		return error('missing accounting identity for ${root}')
	}
	return id
}

fn check_process_affinity(pid int, expected u64) ! {
	root := '/proc/${pid}'
	id := accounting_id(root)!
	mask := activityproc.process_cpu_affinity(pid) or {
		return error('missing CPU affinity for ${root}')
	}
	if mask != expected || accounting_id(root)! != id {
		return error('CPU affinity or accounting identity differed for ${root}: got ${mask}, expected ${expected}')
	}
}

fn check_leader_scheduling(pid int, expected activityproc.LeaderScheduling) ! {
	root := '/proc/${pid}'
	id := accounting_id(root)!
	scheduling := activityproc.process_leader_scheduling(pid) or {
		return error('missing leader scheduling for ${root}')
	}
	if scheduling != expected || accounting_id(root)! != id {
		return error('leader scheduling or accounting identity differed for ${root}: got ${scheduling}, expected ${expected}')
	}
}

fn set_leader_scheduler(policy i32, priority i32) bool {
	return unsafe { C.syscall(isize(C.SYS_sched_setscheduler), i32(0), policy, &priority) } == 0
}

fn check_realtime_leader() ! {
	pid := os.getpid()
	check_leader_scheduling(pid, activityproc.LeaderScheduling{})!
	if !set_leader_scheduler(C.SCHED_RR, 12) { return error('set real-time leader scheduling') }
	defer { set_leader_scheduler(C.SCHED_OTHER, 0) }
	check_leader_scheduling(pid, activityproc.LeaderScheduling{policy: .round_robin, realtime_priority: 12})!
	if !set_leader_scheduler(C.SCHED_OTHER, 0) { return error('restore default leader scheduling') }
	check_leader_scheduling(pid, activityproc.LeaderScheduling{})!
}

fn check_security_proc(root string, expected activityproc.ProcessSecurity) !u64 {
	status := activityproc.process_status(os.read_file(root + '/status')!)
	id := status.accounting_id or { return error('missing security accounting identity for ${root}') }
	if status.security != expected { return error('unexpected security status for ${root}: ${status.security}') }
	if accounting_id(root)! != id { return error('changed security accounting identity for ${root}') }
	return id
}

fn install_allow_filters() ! {
	// Two single-instruction allow filters exercise the kernel count without
	// changing the system calls needed by the rest of the ordinary fixture.
	instruction := FilterInstruction{code: 6, k: 0x7fff0000}
	program := FilterProgram{len: 1, filter: &instruction}
	unsafe {
		if C.prctl(C.PR_SET_NO_NEW_PRIVS, usize(1), usize(0), usize(0), usize(0)) != 0
			|| C.prctl(C.PR_SET_SECCOMP, usize(2), &program, usize(0), usize(0)) != 0
			|| C.prctl(C.PR_SET_SECCOMP, usize(2), &program, usize(0), usize(0)) != 0
			|| C.prctl(C.PR_GET_NO_NEW_PRIVS, usize(0), usize(0), usize(0), usize(0)) != 1
			|| C.prctl(C.PR_GET_SECCOMP, usize(0), usize(0), usize(0), usize(0)) != 2 {
			return error('enable and query the ordinary child security state')
		}
	}
}

fn check_strict_security(parent_id u64) ! {
	mut ready := [2]i32{}
	mut release := [2]i32{}
	if C.pipe(&ready[0]) != 0 || C.pipe(&release[0]) != 0 { return error('strict fixture pipes') }
	child := i32(C.fork())
	if child < 0 { return error('could not fork strict child') }
	if child == 0 {
		C.close(ready[0])
		C.close(release[1])
		unsafe {
			if C.setgid(1000) != 0 || C.setuid(1000) != 0
				|| C.prctl(C.PR_SET_NO_NEW_PRIVS, usize(1), usize(0), usize(0), usize(0)) != 0
				|| C.prctl(C.PR_SET_SECCOMP, usize(1), usize(0), usize(0), usize(0)) != 0 {
				exit(1)
			}
			mut byte := u8(1)
			// Use only the calls admitted by strict mode. The libc exit wrapper
			// may issue exit_group, which strict mode does not permit.
			notified := C.syscall(isize(C.SYS_write), isize(ready[1]), &byte, usize(1)) == 1
			released := C.syscall(isize(C.SYS_read), isize(release[0]), &byte, usize(1)) == 1
			C.syscall(isize(C.SYS_exit), isize(if notified && released { 0 } else { 1 }))
		}
		exit(1)
	}
	C.close(ready[1])
	C.close(release[0])
	mut byte := u8(0)
	received := C.read(ready[0], &byte, 1)
	C.close(ready[0])
	observed := check_security_proc('/proc/${child}', strict_security)
	released := C.write(release[1], &byte, 1)
	C.close(release[1])
	mut status := i32(0)
	if C.waitpid(child, &status, 0) != child || status != 0 || received != 1 || released != 1 {
		return error('strict child synchronization')
	}
	if observed! == parent_id { return error('strict child shares parent accounting identity') }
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

fn run_child(parent_id u64, affinity u64, ready i32, release i32) ! {
	if C.setgid(1000) != 0 || C.setuid(1000) != 0 { return error('ordinary identity') }
	parent_pid := C.getppid()
	foreign_status := activityproc.process_status(os.read_file('/proc/${parent_pid}/status')!)
	check_ordinary_filesystem_credentials(parent_pid, foreign_status)!
	if foreign_status.capabilities.effective == none || foreign_status.inspected_capabilities(parent_pid) != activityproc.ProcessCapabilities{} {
		return error('ordinary reader did not enforce protected capability inspection for a foreign process')
	}
	ordinary_caps := inspect_own_capabilities()!
	if ordinary_caps.effective != ?u64(0) || ordinary_caps.permitted != ?u64(0) || ordinary_caps.ambient != ?u64(0) {
		return error('ordinary reader did not observe live zero capability masks')
	}
	mut foreign_mask := u64(0)
	if unsafe { C.syscall(isize(C.SYS_sched_getaffinity), parent_pid, usize(sizeof(u64)), &foreign_mask) } != sizeof(u64)
		|| foreign_mask == 0 || activityproc.process_cpu_affinity(parent_pid) != none {
		return error('ordinary child did not preserve foreign process inspection permissions')
	}
	if unsafe { C.syscall(isize(C.SYS_sched_setaffinity), i32(0), usize(sizeof(u64)), &affinity) } != 0 {
		return error('could not pin the ordinary process leader to a present CPU')
	}
	check_process_affinity(os.getpid(), affinity)!
	if activityproc.cpu_affinity_text(affinity) != (if affinity == 2 { '1' } else { '0' }) {
		return error('ordinary leader CPU affinity did not format its single present CPU')
	}
	foreign_stat := os.read_file('/proc/${parent_pid}/task/${parent_pid}/stat')!
	if activityproc.parse_leader_scheduling(foreign_stat, parent_pid) == none
		|| activityproc.process_leader_scheduling(parent_pid) != none {
		return error('ordinary reader did not enforce protected scheduling inspection for a foreign process')
	}
	check_leader_scheduling(os.getpid(), activityproc.LeaderScheduling{})!
	if C.setpriority(C.PRIO_PROCESS, 0, ordinary_scheduling.nice) != 0
		|| !set_leader_scheduler(C.SCHED_BATCH, 0) {
		return error('set ordinary leader batch scheduling and nice value')
	}
	check_leader_scheduling(os.getpid(), ordinary_scheduling)!
	minor_fault_delta := check_ordinary_page_faults(os.getpid())!
	check_ordinary_split_cpu(os.getpid())!
	check_getrlimit(96, 192)!
	root := '/proc/${os.getpid()}'
	if check_proc(root, 96, 192)! == parent_id {
		return error('child shares parent accounting identity')
	}
	check_memory_syscalls(memlock_limit, address_limit)!
	child_id := check_memory_proc(root, memlock_limit, address_limit, 0)!
	if child_id == parent_id { return error('child memory accounting ID aliases parent') }
	if check_security_proc(root, disabled_security)! != child_id { return error('initial child security identity changed') }
	install_allow_filters()!
	if check_security_proc(root, filtered_security)! != child_id { return error('filtered child security identity changed') }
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
	if C.write(ready, &minor_fault_delta, u32(sizeof(u64))) != sizeof(u64)
		|| C.read(release, &byte, 1) != 1 {
		return error('zero-limit child synchronization')
	}
}

fn check_child(child i32, ready i32, release i32, parent_id u64, affinity u64) ! {
	mut minor_fault_delta := u64(0)
	if C.read(ready, &minor_fault_delta, u32(sizeof(u64))) != sizeof(u64)
		|| minor_fault_delta < touched_pages {
		return error('zero-limit child did not report its page-fault delta')
	}
	report('HWTEST DETAIL minor fault delta after sibling ran: ${minor_fault_delta}, major fault delta: 0')
	report('HWTEST CASE root and UID 1000 matched finite RLIMIT_NOFILE values to proc and accounting identity')
	if check_proc('/proc/${child}', 0, 0)! == parent_id { return error('parent identity in child status') }
	if check_memory_proc('/proc/${child}', memlock_limit, address_limit, u64(C.getpagesize()))! == parent_id {
		return error('parent identity in live child memory status')
	}
	if check_security_proc('/proc/${child}', filtered_security)! == parent_id {
		return error('parent identity in live child security status')
	}
	check_process_affinity(child, affinity)!
	report('HWTEST CASE root and UID 1000 verified leader CPU affinity and foreign inspection denial')
	check_leader_scheduling(child, ordinary_scheduling)!
	report('HWTEST CASE root and UID 1000 verified live leader scheduling, nice and foreign inspection denial')
	check_root_reads_ordinary_page_faults(child)!
	report('HWTEST CASE root and UID 1000 matched process page faults to stat and getrusage under protected inspection')
	check_root_split_cpu(child)!
	report('HWTEST CASE root and UID 1000 matched split process CPU time to stat and getrusage under protected inspection')
	report('HWTEST CASE split CPU utilization matched getrusage during work and measured zero while blocked')
	byte := u8(1)
	if C.write(release, &byte, 1) != 1 { return error('zero-limit child release') }
	report('HWTEST CASE parent observed a stable zero soft and hard limit on its live child')
}

fn run() ! {
	check_getrlimit(1024, 1048576)!
	check_root_filesystem_credentials(os.getpid())!
	report('HWTEST DETAIL filesystem credentials uid=2402 gid=2403 umask=0027 raw_zero=00')
	check_live_capability_drop()!
	mut machine_mask := u64(0)
	if unsafe { C.syscall(isize(C.SYS_sched_getaffinity), i32(0), usize(sizeof(u64)), &machine_mask) } != sizeof(u64)
		|| machine_mask & 1 == 0 {
		return error('fixture did not observe the boot CPU in the leader mask')
	}
	check_process_affinity(os.getpid(), machine_mask)!
	check_realtime_leader()!
	child_affinity := if machine_mask & 2 != 0 { u64(2) } else { u64(1) }
	root := '/proc/${os.getpid()}'
	parent_id := check_proc(root, 1024, 1048576)!
	if check_security_proc(root, disabled_security)! != parent_id { return error('root security accounting identity changed') }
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
		run_child(parent_id, child_affinity, ready[1], release[0]) or {
			report('HWTEST FAIL open-file-limits: ${err}')
			exit(1)
		}
		exit(0)
	}
	C.close(ready[1])
	C.close(release[0])
	result := check_child(child, ready[0], release[1], parent_id, child_affinity)
	C.close(ready[0])
	C.close(release[1])
	mut status := i32(0)
	waited := C.waitpid(child, &status, 0)
	result!
	if waited != child || status != 0 { return error('ordinary read failed') }
	report('HWTEST CASE root and UID 1000 verified capability masks, policy changes and foreign inspection denial')
	report('HWTEST CASE root and UID 1000 verified filesystem UIDs, GIDs and octal umasks under protected inspection')
	report('HWTEST CASE root and UID 1000 verified memory limits and the UID 1000 locked page returned to zero')
	check_strict_security(parent_id)!
	report('HWTEST CASE stable root and UID 1000 status matched disabled, filter and strict seccomp states')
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
