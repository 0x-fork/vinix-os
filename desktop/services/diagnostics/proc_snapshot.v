// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.activitygroupio
import os

$if linux {
	#include <sys/vfs.h>
	fn C.fstatfs(int, &C.statfs) int
	struct C.statfs {
		f_type i64
	}
}

fn open_inspection_procfs() !int {
	$if linux {
		fd := C.open(c'/proc', C.O_RDONLY | C.O_DIRECTORY | C.O_NOFOLLOW | C.O_CLOEXEC, 0)
		if fd < 0 { return task_read_error('directory', C.errno) }
		mut filesystem := C.statfs{}
		if C.fstatfs(fd, unsafe { &filesystem }) != 0 || filesystem.f_type != 0x9fa0 {
			C.close(fd)
			return error('process inspection requires procfs')
		}
		return fd
	} $else {
		return error('process inspection requires procfs')
	}
}

fn open_inspection_entry(proc_fd int, directory string, entry string) !int {
	path := directory + '/' + entry
	defer { unsafe { path.free() } }
	// Resolve beneath the pinned procfs mount and refuse nested mounts and links.
	fd := activitygroupio.open_control(proc_fd, path.str)
	if fd < 0 { return task_read_error(entry, C.errno) }
	return fd
}

fn live_process_identity(pid int, status TaskStatus) !u64 {
	if status.pid != pid || status.tid != pid || status.state == 'zombie' || status.accounting_id == 0 {
		return error('live process identity is unavailable')
	}
	return status.accounting_id
}

fn parse_process_counter_interval(args []string, syntax string, resource string) !(int, int) {
	if args.len != 2 { return error('usage: vinix-diagnostics ${syntax}') }
	pid := positive_id(args[0])!
	seconds := decimal(args[1]) or { 0 }
	if seconds < 1 || seconds > 10 {
		return error('process ${resource} sampling duration must be 1 to 10 seconds')
	}
	return pid, seconds
}

// Reserve the last byte of the buffer to detect a truncated procfs read.
fn read_proc_snapshot(path string, buffer &u8, capacity int) !int {
	mut file := os.open(path)!
	defer { file.close() }
	mut length := 0
	for length < capacity {
		count := file.read_into_ptr(unsafe { buffer + length }, capacity - length) or {
			if err is os.Eof { break }
			return err
		}
		if count == 0 { break }
		length += count
	}
	if length == capacity { return error('${path} exceeds the snapshot read limit') }
	return length
}
