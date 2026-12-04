// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.activityproc
import os

#include <linux/capability.h>
#include <sys/prctl.h>
#include <sys/syscall.h>

struct C.__user_cap_header_struct {
	version u32
	pid     i32
}

struct C.__user_cap_data_struct {
mut:
	effective   u32
	permitted   u32
	inheritable u32
}

fn own_capability_words() ![2]C.__user_cap_data_struct {
	header := C.__user_cap_header_struct{version: u32(C._LINUX_CAPABILITY_VERSION_3)}
	mut data := [2]C.__user_cap_data_struct{}
	if unsafe { C.syscall(isize(C.SYS_capget), &header, &data[0]) } != 0 {
		return error('read caller capabilities with capget')
	}
	return data
}

fn inspect_own_capabilities() !activityproc.ProcessCapabilities {
	pid := os.getpid()
	root := '/proc/${pid}'
	status := activityproc.process_status(os.read_file(root + '/status')!)
	id := status.accounting_id or { return error('missing capability accounting identity') }
	current := status.inspected_capabilities(pid)
	data := own_capability_words()!
	mut bounding := u64(0)
	mut ambient := u64(0)
	for index in 0 .. 64 {
		bound := C.prctl(C.PR_CAPBSET_READ, usize(index), usize(0), usize(0), usize(0))
		if bound < 0 { break }
		active := C.prctl(C.PR_CAP_AMBIENT, usize(C.PR_CAP_AMBIENT_IS_SET), usize(index), usize(0), usize(0))
		if active < 0 { return error('read caller ambient capability') }
		bounding |= u64(bound) << index
		ambient |= u64(active) << index
	}
	expected := activityproc.ProcessCapabilities{
		inheritable: u64(data[0].inheritable) | u64(data[1].inheritable) << 32
		permitted:   u64(data[0].permitted) | u64(data[1].permitted) << 32
		effective:   u64(data[0].effective) | u64(data[1].effective) << 32
		bounding:    bounding
		ambient:     ambient
	}
	if current != expected || accounting_id(root)! != id {
		return error('capability masks or accounting identity differ from live kernel state')
	}
	return current
}

fn check_capability_drop_child() ! {
	before := inspect_own_capabilities()!
	capability := int(C.CAP_CHOWN)
	bit := u64(1) << capability
	if (before.effective or { 0 }) & bit == 0 || (before.permitted or { 0 }) & bit == 0
		|| (before.bounding or { 0 }) & bit == 0 {
		return error('fixture started without CAP_CHOWN')
	}
	header := C.__user_cap_header_struct{version: u32(C._LINUX_CAPABILITY_VERSION_3)}
	mut data := own_capability_words()!
	data[0].effective &= ~u32(bit)
	data[0].permitted &= ~u32(bit)
	if C.prctl(C.PR_CAPBSET_DROP, usize(capability), usize(0), usize(0), usize(0)) != 0
		|| unsafe { C.syscall(isize(C.SYS_capset), &header, &data[0]) } != 0 {
		return error('lower the isolated child capability policy')
	}
	after := inspect_own_capabilities()!
	if after.effective != ?u64((before.effective or { 0 }) & ~bit)
		|| after.permitted != ?u64((before.permitted or { 0 }) & ~bit)
		|| after.bounding != ?u64((before.bounding or { 0 }) & ~bit) {
		return error('the live capability masks did not reflect the policy change')
	}
}

fn check_live_capability_drop() ! {
	child := i32(C.fork())
	if child < 0 { return error('fork isolated capability fixture') }
	if child == 0 {
		check_capability_drop_child() or {
			report('HWTEST FAIL capability drop: ${err}')
			exit(1)
		}
		exit(0)
	}
	mut status := i32(0)
	if C.waitpid(child, &status, 0) != child || status != 0 {
		return error('isolated capability policy check failed')
	}
}
