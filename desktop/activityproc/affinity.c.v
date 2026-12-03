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
fn C.activity_proc_affinity_open(&char, int, ...int) int

@[c: 'close']
fn C.activity_proc_affinity_close(int) int

@[c: 'read']
fn C.activity_proc_affinity_read(int, voidptr, u64) i64

// Vinix returns up to one 64-bit scheduler mask for a thread ID. A PID
// selects its leader. The caller binds this result to a live accounting ID.
pub fn process_cpu_affinity(pid int) ?u64 {
	$if linux {
		if pid <= 0 { return none }
		mut mask := u64(0)
		read := unsafe { C.activity_proc_affinity_syscall(i64(C.SYS_sched_getaffinity), i32(pid), u64(sizeof(mask)), &mask) }
		if read != sizeof(mask) || mask == 0 { return none }

		// The syscall uses its scheduling permission rule. A bounded read of
		// auxv rechecks the same live inspection permission as maps before
		// releasing a result to the inspector.
		path := '/proc/${pid}/auxv'
		defer { unsafe { path.free() } }
		fd := C.activity_proc_affinity_open(&char(path.str), C.O_RDONLY | C.O_NONBLOCK | C.O_CLOEXEC, 0)
		if fd < 0 { return none }
		defer { C.activity_proc_affinity_close(fd) }
		mut byte := u8(0)
		if C.activity_proc_affinity_read(fd, &byte, 1) < 0 { return none }
		return mask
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
