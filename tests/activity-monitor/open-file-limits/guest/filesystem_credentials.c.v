// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.activityproc
import os

#include <sys/fsuid.h>
#include <sys/stat.h>

fn C.setfsuid(u32) i32
fn C.setfsgid(u32) i32
fn C.umask(u32) u32

fn check_filesystem_credentials(pid int, expected activityproc.ProcessFilesystemCredentials, raw_mask string) !u64 {
	proc := '/proc/${pid}'
	raw := os.read_file(proc + '/status')!
	status := activityproc.process_status(raw)
	id := status.accounting_id or { return error('missing filesystem credential accounting ID') }
	if !raw.contains('\nUmask:\t${raw_mask}\n')
		|| status.inspected_details(pid).filesystem_credentials != expected || accounting_id(proc)! != id {
		return error('protected filesystem credentials, umask bytes, or accounting identity differed for ${proc}')
	}
	return id
}

fn check_root_filesystem_credentials(pid int) ! {
	old_mask := C.umask(0)
	defer { C.umask(old_mask) }
	zero := activityproc.ProcessFilesystemCredentials{uid: u64(0), gid: u64(0), umask: u64(0)}
	id := check_filesystem_credentials(pid, zero, '00')!
	old_gid := C.setfsgid(2403)
	old_uid := C.setfsuid(2402)
	defer {
		C.setfsuid(u32(old_uid))
		C.setfsgid(u32(old_gid))
	}
	if C.setfsuid(max_u32) != 2402 || C.setfsgid(max_u32) != 2403 || C.umask(0o27) != 0 {
		return error('set and verify distinct filesystem IDs and octal umask')
	}
	custom := activityproc.ProcessFilesystemCredentials{uid: u64(2402), gid: u64(2403), umask: u64(0o27)}
	if check_filesystem_credentials(pid, custom, '027')! != id {
		return error('accounting identity changed when root changed filesystem settings')
	}
	raw := os.read_file('/proc/${pid}/status')!
	if !raw.contains('\nUid:\t0\t0\t0\t2402\n') || !raw.contains('\nGid:\t0\t0\t0\t2403\n') {
		return error('filesystem identity did not occupy the fourth proc credential fields')
	}
}

fn check_ordinary_filesystem_credentials(parent_pid int, foreign activityproc.ProcessStatus) ! {
	if foreign.filesystem_credentials.uid != ?u64(0) || foreign.filesystem_credentials.gid != ?u64(0)
		|| foreign.filesystem_credentials.umask == none
		|| foreign.inspected_details(parent_pid).filesystem_credentials != activityproc.ProcessFilesystemCredentials{} {
		return error('ordinary reader did not enforce protected filesystem credentials for root')
	}
	if C.setfsuid(max_u32) != 1000 || C.setfsgid(max_u32) != 1000 {
		return error('ordinary process filesystem IDs differ from configured IDs')
	}
	old_mask := C.umask(0o77)
	defer { C.umask(old_mask) }
	expected := activityproc.ProcessFilesystemCredentials{uid: u64(1000), gid: u64(1000), umask: u64(0o77)}
	check_filesystem_credentials(os.getpid(), expected, '077')!
}
