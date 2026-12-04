// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.activityproc
import time

struct CapturedProcessStat {
	identity   u64
	at_ns      u64
	accounting activityproc.ProcessAccounting
}

// Reading auxv invokes the kernel's protected process-inspection check.
fn check_process_stat_inspection(auxv int, resource string) ! {
	mut byte := u8(0)
	defer { clear_task_bytes(&byte, 1) }
	if C.diagnostics_pread(auxv, &byte, 1, 0) < 0 {
		return task_read_error('${resource} access', C.errno)
	}
}

fn capture_process_stat(pid int, resource string) !CapturedProcessStat {
	proc_fd := open_inspection_procfs()!
	defer { C.close(proc_fd) }
	directory := pid.str()
	defer { unsafe { directory.free() } }
	status_fd := open_inspection_entry(proc_fd, directory, 'status')!
	defer { C.close(status_fd) }
	before := live_process_identity(pid, read_task_status(status_fd)!)!
	auxv_fd := open_inspection_entry(proc_fd, directory, 'auxv')!
	defer { C.close(auxv_fd) }
	check_process_stat_inspection(auxv_fd, resource)!
	stat_fd := open_inspection_entry(proc_fd, directory, 'stat')!
	defer { C.close(stat_fd) }
	mut stat := [1024]u8{}
	defer { clear_task_bytes(&stat[0], uint(stat.len)) }
	count := C.diagnostics_pread(stat_fd, &stat[0], stat.len, 0)
	if count < 0 { return task_read_error('${resource} counters', C.errno) }
	at_ns := time.sys_mono_now()
	check_process_stat_inspection(auxv_fd, resource)!
	after := live_process_identity(pid, read_task_status(status_fd)!)!
	if before != after { return error('process changed during ${resource} inspection') }
	accounting := activityproc.parse_process_accounting(unsafe { tos(&stat[0], count) }, pid) or {
		return error('invalid process ${resource} counters')
	}
	return CapturedProcessStat{identity: before, at_ns: at_ns, accounting: accounting}
}
