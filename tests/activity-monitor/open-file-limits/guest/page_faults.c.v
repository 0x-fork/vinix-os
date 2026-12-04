// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.activityproc
import os

#include <pthread.h>

@[typedef]
struct C.pthread_t {}

struct C.rusage {
	ru_utime  C.timeval
	ru_stime  C.timeval
	ru_minflt i64
	ru_majflt i64
}

fn C.pthread_create(&C.pthread_t, voidptr, fn (voidptr) voidptr, voidptr) i32
fn C.pthread_join(C.pthread_t, voidptr) i32
fn C.getrusage(i32, &C.rusage) i32

const touched_pages = 32

fn touch_fault_pages() bool {
	page := uint(C.getpagesize())
	// Reserve enough address space for Vinix to use demand paging.
	length := uint(64 * 1024 * 1024)
	mapping := C.mmap(unsafe { nil }, length, C.PROT_READ | C.PROT_WRITE, C.MAP_PRIVATE | C.MAP_ANONYMOUS, -1, 0)
	if mapping == voidptr(C.MAP_FAILED) { return false }
	unsafe {
		bytes := &u8(mapping)
		for index in 0 .. touched_pages {
			bytes[uint(index) * page] = u8(index + 1)
		}
	}
	return C.munmap(mapping, length) == 0
}

fn page_fault_thread(_context voidptr) voidptr {
	return if touch_fault_pages() { unsafe { nil } } else { voidptr(1) }
}

fn usage_page_faults(who i32) !activityproc.ProcessPageFaults {
	mut usage := C.rusage{}
	if C.getrusage(who, &usage) != 0 || usage.ru_minflt < 0 || usage.ru_majflt < 0 {
		return error('read page faults with getrusage')
	}
	return activityproc.ProcessPageFaults{minor: u64(usage.ru_minflt), major: u64(usage.ru_majflt)}
}

fn check_ordinary_page_faults(pid int) !u64 {
	parent := C.getppid()
	if raw_stat_page_faults('/proc/${parent}/stat', 10)! == activityproc.ProcessPageFaults{}
		|| activityproc.process_page_faults(parent) != none {
		return error('ordinary caller read protected fault counters for a foreign process')
	}
	root := '/proc/${pid}'
	id := accounting_id(root)!
	before := usage_page_faults(C.RUSAGE_SELF)!
	sampled_before := activityproc.process_page_faults(pid) or {
		return error('missing baseline ordinary process page faults')
	}
	if accounting_id(root)! != id { return error('ordinary baseline identity changed') }
	leader_before := usage_page_faults(C.RUSAGE_THREAD)!
	mut worker := C.pthread_t{}
	mut result := unsafe { nil }
	if C.pthread_create(&worker, unsafe { nil }, page_fault_thread, unsafe { nil }) != 0
		|| unsafe { C.pthread_join(worker, &result) } != 0 || result != unsafe { nil } {
		return error('touch anonymous pages from an ordinary sibling thread')
	}
	// Give the reaped-child fields a different, nonzero reading.
	child := i32(C.fork())
	if child < 0 { return error('fork page-fault fixture') }
	if child == 0 { C._exit(if touch_fault_pages() { 0 } else { 1 }) }
	mut status := i32(0)
	if C.waitpid(child, &status, 0) != child || status != 0 {
		return error('reap forked page-fault fixture')
	}
	children := usage_page_faults(C.RUSAGE_CHILDREN)!
	if children.minor < touched_pages || children.major != 0 {
		return error('reaped child did not report its anonymous page faults')
	}
	lower := usage_page_faults(C.RUSAGE_SELF)!
	sampled := activityproc.process_page_faults(pid) or { return error('missing ordinary process page faults') }
	upper := usage_page_faults(C.RUSAGE_SELF)!
	leader_after := usage_page_faults(C.RUSAGE_THREAD)!
	if lower.minor < before.minor + touched_pages || sampled.minor < lower.minor
		|| upper.minor < sampled.minor || sampled.major != before.major || sampled.major != upper.major
		|| sampled.major != lower.major || leader_after.minor < leader_before.minor
		|| sampled_before.minor < before.minor || sampled.minor < sampled_before.minor
		|| sampled.minor - sampled_before.minor < touched_pages || sampled.major != sampled_before.major
		|| upper.minor - before.minor < leader_after.minor - leader_before.minor + touched_pages
		|| accounting_id(root)! != id {
		return error('ordinary process fault counts disagreed with getrusage or process identity')
	}
	return sampled.minor - sampled_before.minor
}

fn raw_stat_page_faults(path string, first_field int) !activityproc.ProcessPageFaults {
	row := os.read_file(path)!
	delimiter := row.last_index(') ') or { return error('missing command delimiter in raw stat fixture reading') }
	// After the command, element zero is the process state (field three).
	fields := row[delimiter + 2..].trim_space().split(' ')
	if fields.len < first_field { return error('short raw stat fixture reading') }
	return activityproc.ProcessPageFaults{minor: fields[first_field - 3].u64(),
		major: fields[first_field - 1].u64()}
}

fn check_root_reads_ordinary_page_faults(pid int) ! {
	root := '/proc/${pid}'
	id := accounting_id(root)!
	process := raw_stat_page_faults(root + '/stat', 10)!
	leader := raw_stat_page_faults(root + '/task/${pid}/stat', 10)!
	children := raw_stat_page_faults(root + '/stat', 11)!
	sampled := activityproc.process_page_faults(pid) or { return error('root could not read child faults') }
	if sampled != process || sampled.minor < leader.minor + touched_pages || children.minor < touched_pages
		|| children.major != 0 || sampled.major != leader.major || accounting_id(root)! != id {
		return error('root fault sample disagreed with process stat, task stat, or reaped child totals')
	}
	C.usleep(20_000)
	resampled := activityproc.process_page_faults(pid) or {
		return error('root could not reread child faults')
	}
	if resampled != sampled || accounting_id(root)! != id {
		return error('blocked child page-fault sample or identity changed')
	}
	report('HWTEST CASE blocked process kept both page-fault counters stable across two samples')
	report('HWTEST DETAIL page faults pid=${pid} process_minor=${sampled.minor} process_major=${sampled.major} leader_minor=${leader.minor} reaped_minor=${children.minor}')
}
