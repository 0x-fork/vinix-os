// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.activityhistory
import desktop.activityproc
import os
import time

#include <fcntl.h>
#include <sys/reboot.h>
#include <sys/wait.h>
#include <unistd.h>

fn C.reboot(int) int
fn C.setgid(u32) int
fn C.setuid(u32) int
fn C.waitpid(int, &int, int) int
fn C.pread(int, voidptr, usize, i64) isize
fn C.pwrite(int, voidptr, usize, i64) isize
fn C.fsync(int) int

const serial_device = $if arm64 { c'/dev/console' } $else { c'/dev/com1' }
const disk_device = $if arm64 { c'/dev/vda' } $else { c'/dev/sd0' }
const disk_offset = 16 * 1024 * 1024
const disk_bytes = 4096

fn report(line string) {
	fd := C.open(serial_device, C.O_WRONLY | C.O_CLOEXEC, 0)
	text := line + '\n'
	C.write(if fd >= 0 { fd } else { 1 }, text.str, u32(text.len))
	if fd >= 0 { C.close(fd) }
}

fn self_identity() !u64 {
	status := activityproc.process_status(os.read_file('/proc/self/status')!)
	return status.accounting_id or { return error('missing process accounting ID') }
}

fn self_disk_totals() ![2]u64 {
	text := os.read_file('/proc/self/io')!
	read := activityhistory.field(text, 'read_bytes') or { return error('missing read_bytes') }
	write := activityhistory.field(text, 'write_bytes') or { return error('missing write_bytes') }
	return [read, write]!
}

fn run_worker(fd int) ! {
	if C.setgid(1000) != 0 || C.setuid(1000) != 0 { return error('could not drop worker credentials') }
	identity := self_identity()!
	if identity == 0 { return error('missing nonzero accounting ID') }
	before := self_disk_totals()!
	mut data := [disk_bytes]u8{}
	if C.pread(fd, unsafe { &data[0] }, data.len, disk_offset) != data.len || data[0] != 0 {
		return error('worker could not read fixture disk')
	}
	for index, byte in 'VINIX-ACTIVITY-WRITE' {
		data[index] = byte
	}
	if C.pwrite(fd, unsafe { &data[0] }, data.len, disk_offset) != data.len || C.fsync(fd) != 0 {
		return error('worker could not write fixture disk')
	}
	after := self_disk_totals()!
	if after != [before[0] + disk_bytes, before[1] + disk_bytes]! || self_identity()! != identity {
		return error('unexpected worker counters ${before} -> ${after}')
	}
	time.sleep(30 * time.millisecond)
	if self_disk_totals()! != after { return error('idle process gained disk bytes') }
	foreign := os.read_file('/proc/1/io') or { '' }
	if foreign.contains('read_bytes:') || foreign.contains('write_bytes:') {
		return error('ordinary reader saw another process’s disk counters')
	}
}

fn run() ! {
	fd := C.open(disk_device, C.O_RDWR | C.O_CLOEXEC, 0)
	if fd < 0 { return error('could not open fixture disk') }
	defer { C.close(fd) }
	mut header := [disk_bytes]u8{}
	if C.pread(fd, unsafe { &header[0] }, header.len, 0) != header.len
		|| unsafe { tos(&header[0], 'VINIX-ACTIVITY-DISK'.len) } != 'VINIX-ACTIVITY-DISK' {
		return error('unrecognized fixture disk')
	}
	before := self_disk_totals()!
	pid := C.fork()
	if pid < 0 { return error('could not fork ordinary worker') }
	if pid == 0 {
		run_worker(fd) or {
			report('HWTEST FAIL process-disk-io worker ${err}')
			exit(1)
		}
		exit(0)
	}
	mut status := 0
	if C.waitpid(pid, &status, 0) != pid || status != 0 { return error('ordinary worker failed') }
	if self_disk_totals()! != before { return error('worker disk bytes leaked into the parent counters') }
	report('HWTEST INFO ordinary worker read 4096 bytes and wrote 4096 bytes')
	report('HWTEST INFO idle counters stayed unchanged and foreign process remained private')
}

fn main() {
	report('HWTEST START process-disk-io')
	run() or {
		report('HWTEST FAIL process-disk-io ${err}')
		C.reboot(C.RB_POWER_OFF)
		exit(1)
	}
	report('HWTEST PASS process-disk-io')
	C.reboot(C.RB_POWER_OFF)
}
