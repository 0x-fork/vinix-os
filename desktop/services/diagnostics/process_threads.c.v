// SPDX-License-Identifier: GPL-2.0-or-later
module main

import desktop.activitygroupio

#include <dirent.h>

fn C.fdopendir(int) voidptr
fn C.readdir(voidptr) &C.dirent
fn C.closedir(voidptr) int

$if linux {
	#include <sys/vfs.h>
	fn C.fstatfs(int, &C.statfs) int
	struct C.statfs {
		f_type isize
	}
}

const process_threads_syntax = 'process-threads-json PID'
const max_process_threads = 128

struct ProcessThreadsReport {
	version int = 1
	pid     int
	threads []ProcessThreadReading
}

struct ProcessThreadReading {
	tid            int
	state          string
	syscall_number ?int
}

struct ProcessThreadScope {
	proc_fd    int
	syscall_fd int
	status_fd  int
	pid        int
	directory  string
	identity   u64
	count      int
}

fn open_thread_procfs() !int {
	$if linux {
		fd := C.open(c'/proc', C.O_RDONLY | C.O_DIRECTORY | C.O_NOFOLLOW | C.O_CLOEXEC, 0)
		if fd < 0 { return task_read_error('directory', C.errno) }
		mut filesystem := C.statfs{}
		if C.fstatfs(fd, unsafe { &filesystem }) != 0 || filesystem.f_type != 0x9fa0 {
			C.close(fd)
			return error('process thread inspection requires procfs')
		}
		return fd
	} $else {
		return error('process thread inspection requires procfs')
	}
}

fn open_thread_entry(proc_fd int, directory string, entry string) !int {
	path := directory + '/' + entry
	defer { unsafe { path.free() } }
	// Resolve beneath the pinned procfs mount and refuse nested mounts and links.
	fd := activitygroupio.open_control(proc_fd, path.str)
	if fd < 0 { return task_read_error(entry, C.errno) }
	return fd
}

fn read_thread_ids(proc_fd int, directory string, pid int, expected_count int) ![]int {
	if expected_count < 1 || expected_count > max_process_threads {
		return error('process thread inventory exceeds ${max_process_threads} threads')
	}
	fd := open_thread_entry(proc_fd, directory, 'task')!
	stream := C.fdopendir(fd)
	if stream == unsafe { nil } {
		read_error := task_read_error('thread directory', C.errno)
		C.close(fd)
		return read_error
	}
	defer { C.closedir(stream) }
	mut tids := []int{cap: expected_count}
	mut complete := false
	defer { if !complete { unsafe { tids.free() } } }
	for {
		C.errno = 0
		entry := C.readdir(stream)
		if entry == unsafe { nil } {
			if C.errno != 0 { return task_read_error('thread directory', C.errno) }
			break
		}
		name := unsafe { tos(&u8(&entry.d_name[0]), int(C.strlen(&entry.d_name[0]))) }
		if name in ['.', '..'] { continue }
		if tids.len == max_process_threads { return error('process thread inventory exceeds ${max_process_threads} threads') }
		if tids.len == expected_count { return error('process thread membership changed during inspection') }
		tid := positive_id(name) or { return error('invalid procfs thread directory entry') }
		tids << tid
	}
	tids.sort()
	if tids.len != expected_count || pid !in tids {
		return error('process thread membership changed during inspection')
	}
	for index in 1 .. tids.len {
		if tids[index] == tids[index - 1] { return error('duplicate procfs thread directory entry') }
	}
	complete = true
	return tids
}

fn (scope ProcessThreadScope) sample_thread(directory string, tid int, syscall_fd int) !ProcessThreadReading {
	status_fd := open_thread_entry(scope.proc_fd, directory, 'status')!
	defer { C.close(status_fd) }
	status := read_task_status(status_fd)!
	if status.accounting_id != scope.identity || status.threads != scope.count {
		return error('process thread membership changed during inspection')
	}
	sample := task_snapshot(TaskTarget{pid: scope.pid, tid: tid}, status, syscall_fd)!
	return ProcessThreadReading{tid: tid, state: sample.state, syscall_number: sample.syscall_number}
}

fn open_thread_scope(pid int) !ProcessThreadScope {
	mut opened := false
	proc_fd := open_thread_procfs()!
	defer { if !opened { C.close(proc_fd) } }
	directory := pid.str()
	defer { if !opened { unsafe { directory.free() } } }
	syscall_fd := open_thread_entry(proc_fd, directory, 'syscall')!
	defer { if !opened { C.close(syscall_fd) } }
	status_fd := open_thread_entry(proc_fd, directory, 'status')!
	defer { if !opened { C.close(status_fd) } }
	initial := read_task_status(status_fd)!
	identity := process_io_identity(pid, initial)!
	// Authorize the pinned leader before enumerating IDs in the process.
	task_snapshot(TaskTarget{pid: pid, tid: pid}, initial, syscall_fd)!
	opened = true
	return ProcessThreadScope{
		proc_fd: proc_fd
		syscall_fd: syscall_fd
		status_fd: status_fd
		pid: pid
		directory: directory
		identity: identity
		count: initial.threads
	}
}

fn (scope ProcessThreadScope) close() {
	C.close(scope.status_fd)
	C.close(scope.syscall_fd)
	C.close(scope.proc_fd)
	unsafe { scope.directory.free() }
}

fn (scope ProcessThreadScope) thread_ids() ![]int {
	return read_thread_ids(scope.proc_fd, scope.directory, scope.pid, scope.count)
}

fn (scope ProcessThreadScope) verify_threads(tids []int) ! {
	remaining := scope.thread_ids()!
	defer { unsafe { remaining.free() } }
	status := read_task_status(scope.status_fd)!
	if remaining != tids || status.threads != scope.count || process_io_identity(scope.pid, status)! != scope.identity {
		return error('process thread membership changed during inspection')
	}
	task_snapshot(TaskTarget{pid: scope.pid, tid: scope.pid}, status, scope.syscall_fd)!
}

fn (scope ProcessThreadScope) member_directory(tid int) string {
	return '${scope.directory}/task/${tid}'
}

fn process_threads(args []string) !ProcessThreadsReport {
	if args.len != 1 { return error('usage: vinix-diagnostics ${process_threads_syntax}') }
	scope := open_thread_scope(positive_id(args[0])!)!
	defer { scope.close() }
	tids := scope.thread_ids()!
	defer { unsafe { tids.free() } }
	mut threads := []ProcessThreadReading{cap: tids.len}
	mut complete := false
	defer { if !complete { unsafe { threads.free() } } }
	for tid in tids {
		member := scope.member_directory(tid)
		defer { unsafe { member.free() } }
		syscall_fd := open_thread_entry(scope.proc_fd, member, 'syscall')!
		defer { C.close(syscall_fd) }
		threads << scope.sample_thread(member, tid, syscall_fd)!
	}
	scope.verify_threads(tids)!
	complete = true
	return ProcessThreadsReport{pid: scope.pid, threads: threads}
}
