// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.diagnosticlog
import json2
import os

fn check_retention_scope(journal diagnosticlog.Journal, directory string, scope string, count int) ! {
	empty := run(program, ['retention', scope])
	if empty.exit_code != 0 || empty.output != json2.encode(diagnosticlog.RetentionReport{}) + '\n' {
		return error('retention did not report two absent journal files: ${empty.output}')
	}
	entry := diagnosticlog.Event{
		...diagnosticlog.event(.process_failed, 'private-retention-fixture', 8124, 59)
		boot_id: '00112233-4455-4677-8899-aabbccddeeff'
	}
	journal.append(entry)!
	line := diagnosticlog.json_line(entry)
	previous := '${line}\n{broken}\n'
	active := ('${line}\n').repeat(count) + line
	old_path := os.join_path(directory, 'events.previous.jsonl')
	active_path := os.join_path(directory, 'events.jsonl')
	os.write_file(old_path, previous)!
	os.chmod(old_path, 0o600)!
	os.write_file(active_path, active)!
	expected := json2.encode(diagnosticlog.RetentionReport{
		previous: diagnosticlog.RetentionFile{ present: true, bytes: previous.len, records: 1, ignored_lines: 1 }
		active:   diagnosticlog.RetentionFile{ present: true, bytes: active.len, records: count, incomplete_bytes: line.len }
	}) + '\n'
	for args in [['retention'], ['retention', scope]] {
		result := run(program, args)
		if result.exit_code != 0 || result.output != expected {
			return error('retention did not match the chosen private file snapshot: ${result.output}')
		}
	}
	admin := run(admin_program, ['diagnostics', 'retention'])
	if admin.exit_code != 0 || admin.output != expected {
		return error('the administrative report differs from the caller report: ${admin.output}')
	}
	refused := run(admin_program, ['diagnostics', 'retention', '--system'])
	if refused.exit_code != 2 || refused.output.contains('max_file_bytes') {
		return error('the administrative retention command accepted a scope override')
	}
}

fn ordinary_retention() ! {
	if C.setgid(1000) != 0 || C.setuid(1000) != 0 || C.geteuid() != 1000 {
		return error('cannot enter the ordinary diagnostics account')
	}
	os.setenv('HOME', private_home, true)
	journal := diagnosticlog.session(private_home)!
	check_retention_scope(journal, os.join_path(private_home, '.vinix-diagnostics'), '--session', 3)!
	denied := run(program, ['retention', '--system'])
	if denied.exit_code != 1 || !denied.output.contains('require root') || denied.output.contains('max_file_bytes') {
		return error('ordinary user was given system retention data')
	}
}

fn test_retention_guest() ! {
	journal := diagnosticlog.system()!
	check_retention_scope(journal, '/var/log/vinix-diagnostics', '--system', 2)!
	help := run(admin_program, ['help', 'diagnostics'])
	if help.exit_code != 0 || '  diagnostics retention' !in help.output.split_into_lines() {
		return error('administrative help omitted the retention command')
	}
	os.chown(private_home, 1000, 1000)!
	child := C.fork()
	if child == 0 {
		ordinary_retention() or {
			report(err.msg())
			C._exit(1)
			return
		}
		C._exit(0)
		return
	}
	mut status := 0
	if child < 0 || C.waitpid(child, &status, 0) != child || status != 0 {
		return error('ordinary account retention checks failed')
	}
	report('HWTEST JOURNAL RETENTION PASS exact current and rotated counts, corrupt and incomplete rows, and caller scope')
}
