// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module authcore

import json2
import os

fn test_authentication_summary_counts_operations_without_exposing_records() ! {
	dir := audit_fixture('summary')!
	defer { os.rmdir_all(dir) or {} }
	path := dir + '/auth.log'
	assert audit_summary(dir + '/missing/auth.log')! == AuthAuditSummary{}
	assert audit_summary(path)! == AuthAuditSummary{}
	os.write_file(path + '.1', '100 pid=33 uid=1000 verify hidden: run arbitrary: denied\n' +
		'101 pid=35 uid=1000 password hidden: changed\none complete legacy line\n')!
	os.chmod(path + '.1', 0o600)!
	os.write_file(path, '102 pid=42 uid=0 sudo /private/example: ok\n' +
		'103 pid=42 uid=0 sudo /private/example: exit 0\n' +
		'104 pid=53 uid=1000 run hidden-action as hidden: exit 1\n' +
		'105 pid=53 uid=1000 run hidden-action: denied [interrupted]\n' +
		'malformed pid=1 uid=0 sudo /private/another: ok\n' +
		'106 pid=61 uid=1000 verify trailing: ok')!
	os.chmod(path, 0o600)!
	assert json2.encode(audit_summary(path)!) == '{"version":1,"verification_records":1,"password_change_records":1,"action_records":1,"sudo_records":2,"other_records":2}'
}

fn test_authentication_summary_bounds_oversized_files_before_counting() ! {
	dir := audit_fixture('summary-suffix')!
	defer { os.rmdir_all(dir) or {} }
	path := dir + '/auth.log'
	old := '100 pid=33 uid=1000 verify early: ok\n'
	recent := '101 pid=55 uid=1000 run recent: exit 0\n'
	os.write_file(path, old + 'x'.repeat(audit_limit + 10) + '\n' + recent)!
	os.chmod(path, 0o600)!
	assert audit_summary(path)! == AuthAuditSummary{ action_records: 1 }
	assert os.read_file(path)! == old + 'x'.repeat(audit_limit + 10) + '\n' + recent
}

fn test_authentication_summary_rejects_unsafe_slots_before_reporting() ! {
	dir := audit_fixture('summary-slot')!
	defer { os.rmdir_all(dir) or {} }
	path := dir + '/auth.log'
	source := dir + '/source'
	text := '100 pid=33 uid=1000 run hidden: exit 0\n'
	os.write_file(path + '.1', text)!
	os.chmod(path + '.1', 0o600)!
	os.write_file(source, text)!
	os.chmod(source, 0o600)!
	os.symlink(source, path)!
	if _ := audit_summary(path) {
		assert false, 'accepted a symlink as the current log'
	}
	os.rm(path)!
	os.link(source, path)!
	if _ := audit_summary(path) {
		assert false, 'accepted a hard link as the current log'
	}
	os.rm(path)!
	os.write_file(path, text)!
	os.chmod(path, 0o644)!
	if _ := audit_summary(path) {
		assert false, 'accepted a public authentication log'
	}
	os.chmod(path, 0o600)!
	os.chmod(dir, 0o755)!
	if _ := audit_summary(path) {
		assert false, 'accepted a public authentication log directory'
	}
}
