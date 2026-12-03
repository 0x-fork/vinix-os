// SPDX-License-Identifier: GPL-2.0-or-later
module activityproc

$if linux {
	#include <fcntl.h>
	#include <sys/syscall.h>
	#include <unistd.h>
}

@[c: 'syscall']
fn C.activity_proc_affinity_syscall(i64, ...) i64

@[c: 'open']
fn C.activity_proc_cpu_open(&char, int, ...int) int

@[c: 'close']
fn C.activity_proc_cpu_close(int) int

@[c: 'read']
fn C.activity_proc_cpu_read(int, voidptr, u64) i64

// Vinix returns up to one 64-bit scheduler mask for a thread ID. A PID
// selects its leader. The caller binds this result to a live accounting ID.
pub fn process_cpu_affinity(pid int) ?u64 {
	$if linux {
		if pid <= 0 { return none }
		mut mask := u64(0)
		read := unsafe { C.activity_proc_affinity_syscall(i64(C.SYS_sched_getaffinity), i32(pid), u64(sizeof(mask)), &mask) }
		if read != sizeof(mask) || mask == 0 { return none }
		if !protected_inspection_allowed(pid) { return none }
		return mask
	} $else {
		return none
	}
}

// Reading auxv applies the kernel's protected process-read permission.
fn protected_inspection_allowed(pid int) bool {
	$if linux {
		if pid <= 0 { return false }
		path := '/proc/${pid}/auxv'
		defer { unsafe { path.free() } }
		fd := C.activity_proc_cpu_open(&char(path.str), C.O_RDONLY | C.O_NONBLOCK | C.O_CLOEXEC, 0)
		if fd < 0 { return false }
		defer { C.activity_proc_cpu_close(fd) }
		mut byte := u8(0)
		return C.activity_proc_cpu_read(fd, &byte, 1) >= 0
	} $else {
		return false
	}
}

// The caller checks the accounting ID again before showing these details.
// Status is readable in cases where protected process inspection is denied.
pub fn (status &ProcessStatus) inspected_details(pid int) ProcessStatus {
	if status.accounting_id == none || !protected_inspection_allowed(pid) {
		return ProcessStatus{}
	}
	return *status
}

pub fn (status &ProcessStatus) inspected_capabilities(pid int) ProcessCapabilities {
	return status.inspected_details(pid).capabilities
}

// Read the three fields together from the leader's task status. A live process
// with remaining threads may have already lost its leader.
pub fn process_leader_scheduling(pid int) ?LeaderScheduling {
	$if linux {
		if pid <= 0 { return none }
		path := '/proc/${pid}/task/${pid}/stat'
		defer { unsafe { path.free() } }
		mut buffer := [proc_stat_read_limit]u8{}
		length := read_protected_process_stat(pid, path, mut buffer)?
		return parse_leader_scheduling(unsafe { tos(&buffer[0], length) }, pid)
	} $else {
		return none
	}
}

// Process stat includes CPU time and faults from all threads. The caller confirms that
// the positive accounting ID still belongs to the inspected process.
pub fn process_accounting(pid int) ?ProcessAccounting {
	$if linux {
		if pid <= 0 { return none }
		path := '/proc/${pid}/stat'
		defer { unsafe { path.free() } }
		mut buffer := [proc_stat_read_limit]u8{}
		length := read_protected_process_stat(pid, path, mut buffer)?
		return parse_process_accounting(unsafe { tos(&buffer[0], length) }, pid)
	} $else {
		return none
	}
}

pub fn process_page_faults(pid int) ?ProcessPageFaults {
	return process_accounting(pid)?.page_faults
}

fn read_protected_process_stat(pid int, path string, mut buffer [proc_stat_read_limit]u8) ?int {
	$if linux {
		fd := C.activity_proc_cpu_open(&char(path.str), C.O_RDONLY | C.O_NONBLOCK | C.O_CLOEXEC, 0)
		if fd < 0 { return none }
		defer { C.activity_proc_cpu_close(fd) }
		length := C.activity_proc_cpu_read(fd, &buffer[0], u64(buffer.len))
		if length <= 0 || length >= buffer.len || !protected_inspection_allowed(pid) { return none }
		return int(length)
	} $else {
		return none
	}
}

fn append_affinity_cpu(mut text [192]u8, start int, cpu int) int {
	mut length := start
	if cpu >= 10 {
		text[length] = u8(`0` + cpu / 10)
		length++
	}
	text[length] = u8(`0` + cpu % 10)
	return length + 1
}

// Format consecutive CPUs as ranges using the same notation as cpuset lists.
pub fn cpu_affinity_text(mask u64) string {
	// The uncompressed list of all CPU IDs and separators fits in 192 bytes.
	mut text := [192]u8{}
	mut length := 0
	for cpu := 0; cpu < 64; cpu++ {
		if mask & (u64(1) << cpu) == 0 { continue }
		if length > 0 {
			text[length] = `,`
			length++
		}
		length = append_affinity_cpu(mut text, length, cpu)
		start := cpu
		for cpu < 63 && mask & (u64(1) << (cpu + 1)) != 0 { cpu++ }
		if cpu > start {
			text[length] = `-`
			length++
			length = append_affinity_cpu(mut text, length, cpu)
		}
	}
	return unsafe { tos(&text[0], length).clone() }
}
