// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import os

#include <fcntl.h>
#include <sys/reboot.h>
#include <sys/wait.h>
#include <unistd.h>

fn C.reboot(int) int
fn C.setgid(u32) int
fn C.setuid(u32) int
fn C.waitpid(int, &int, int) int

const serial_device = $if arm64 { c'/dev/console' } $else { c'/dev/com1' }
const adjustment_path = '/proc/self/oom_score_adj'

fn report(line string) {
	fd := C.open(serial_device, C.O_WRONLY | C.O_CLOEXEC, 0)
	text := line + '\n'
	C.write(if fd >= 0 { fd } else { 1 }, text.str, u32(text.len))
	if fd >= 0 { C.close(fd) }
}

fn accounting_id() !u64 {
	status := os.read_file('/proc/self/status')!
	for line in status.split_into_lines() {
		if !line.starts_with('VinixAccountingId:') { continue }
		id := line.all_after(':').trim_space().u64()
		if id != 0 { return id }
	}
	return error('missing process accounting identity')
}

fn set_adjustment(text string) ! {
	fd := C.open(adjustment_path.str, C.O_WRONLY | C.O_CLOEXEC, 0)
	if fd < 0 { return error('open fixture adjustment') }
	defer { C.close(fd) }
	if C.write(fd, text.str, u32(text.len)) != text.len {
		return error('write fixture adjustment')
	}
}

fn check_adjustment(expected string) ! {
	if os.read_file(adjustment_path)! != expected { return error('unexpected proc adjustment') }
}

fn check_ordinary(parent_id u64) ! {
	if C.setgid(1000) != 0 || C.setuid(1000) != 0 { return error('ordinary identity') }
	id := accounting_id()!
	check_adjustment('-275\n')!
	if id == parent_id || accounting_id()! != id { return error('ordinary accounting identity') }
}

fn run() ! {
	id := accounting_id()!
	check_adjustment('0\n')!
	for value in ['-1000\n', '1000\n', '-275\n'] {
		set_adjustment(value)!
		check_adjustment(value)!
		if accounting_id()! != id { return error('adjustment changed accounting identity') }
	}
	report('HWTEST CASE live OOM adjustment preserved signed bounds and accounting identity')
	pid := C.fork()
	if pid < 0 { return error('could not fork ordinary reader') }
	if pid == 0 {
		check_ordinary(id) or {
			report('HWTEST FAIL oom-adjustment: ${err}')
			exit(1)
		}
		exit(0)
	}
	mut status := 0
	if C.waitpid(pid, &status, 0) != pid || status != 0 { return error('ordinary read failed') }
	report('HWTEST CASE UID 1000 read its inherited OOM adjustment and own accounting identity')
}

fn main() {
	report('HWTEST START oom-adjustment')
	run() or {
		report('HWTEST FAIL oom-adjustment: ${err}')
		C.reboot(C.RB_POWER_OFF)
		exit(1)
	}
	report('HWTEST PASS oom-adjustment')
	C.reboot(C.RB_POWER_OFF)
}
