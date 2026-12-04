// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module authcore

import os
import strconv

#include <errno.h>
#include <fcntl.h>
#include <sys/file.h>

pub struct AuthAuditSummary {
pub:
	version int = 1
pub mut:
	verification_records    int
	password_change_records int
	action_records          int
	sudo_records            int
	other_records           int
}

pub fn read_auth_audit_summary() !AuthAuditSummary {
	if os.geteuid() != 0 {
		return error('only root may read the authentication audit. Use vinix-admin.')
	}
	return audit_summary(auth_audit_path)
}

fn audit_summary(path string) !AuthAuditSummary {
	dir := open_audit_directory(os.dir(path)) or {
		if err.code() == C.ENOENT { return AuthAuditSummary{} }
		return err
	}
	defer { C.close(dir) }
	lock_audit_directory(dir, C.LOCK_SH)!
	name := os.file_name(path)
	mut summary := AuthAuditSummary{}
	for slot in [name + '.1', name] {
		file := open_audit_file(dir, slot, C.O_RDONLY)!
		defer { file.close() }
		accumulate_audit_file(file, mut summary)!
	}
	return summary
}

fn accumulate_audit_file(file AuditFile, mut summary AuthAuditSummary) ! {
	if file.size == 0 { return }
	length := int(if file.size > audit_limit { audit_limit + 1 } else { file.size })
	offset := file.size - length
	mut buffer := []u8{len: length}
	mut received := 0
	for received < length {
		count := C.pread(file.fd, unsafe { &buffer[received] }, uint(length - received),
			offset + received)
		if count < 0 && C.errno == C.EINTR { continue }
		if count <= 0 { return error('cannot read the retained authentication log') }
		received += count
	}
	mut start := 0
	// A bounded suffix of an older log can begin partway through a record.
	mut discard_first := file.size > audit_limit
	for end, byte in buffer {
		if byte != `\n` { continue }
		if !discard_first && end > start {
			line := unsafe { tos(&buffer[start], end - start) }
			summary.count_record(line)
		}
		discard_first = false
		start = end + 1
	}
}

fn audit_operation(line string) string {
	// The first word following the daemon's numeric prefix is fixed by the
	// caller of record(). The details after it can contain arbitrary text.
	parts := line.split_nth(' ', 5)
	if parts.len != 5 || !parts[1].starts_with('pid=') || !parts[2].starts_with('uid=') {
		return ''
	}
	strconv.parse_int(parts[0], 10, 64) or { return '' }
	strconv.parse_uint(parts[1][4..], 10, 32) or { return '' }
	strconv.parse_uint(parts[2][4..], 10, 32) or { return '' }
	return parts[3]
}

fn (mut summary AuthAuditSummary) count_record(line string) {
	if line.ends_with(' [interrupted]') { return }
	match audit_operation(line) {
		'verify' { summary.verification_records++ }
		'password' { summary.password_change_records++ }
		'run' { summary.action_records++ }
		'sudo' { summary.sudo_records++ }
		else { summary.other_records++ }
	}
}
