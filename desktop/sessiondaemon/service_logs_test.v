// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module sessiondaemon

import desktop.sessioncore
import desktop.sessionipc
import os
import rand

fn log_test_home() !string {
	tmp := os.join_path(os.temp_dir(), 'vinix-tail-' + rand.uuid_v4())
	os.mkdir(tmp, mode: 0o700)!
	os.mkdir(os.join_path(tmp, '.vinix-service-logs'), mode: 0o700)!
	return tmp
}

fn test_service_log_line_tail_control_escapes_and_bounded_reads() ! {
	home := log_test_home()!
	defer { os.rmdir_all(home) or {} }
	path := os.join_path(home, '.vinix-service-logs', 'clock-sync.log')
	os.write_file(path, 'first\nsecond\x1b[2J\nlast\xff\x00')!
	os.chmod(path, 0o600)!
	data := service_log_tail(home, 'clock-sync', 2, '')!
	defer { unsafe { data.free() } }
	assert data == sessioncore.service_log_header + 'second\\x1b[2J\nlast\\xff\\x00'
	os.write_file(path, 'first\n\n')!
	blank := service_log_tail(home, 'clock-sync', 1, '')!
	defer { unsafe { blank.free() } }
	assert blank == sessioncore.service_log_header + '\n'

	large := 'x'.repeat(sessioncore.service_log_bytes + 1000)
	defer { unsafe { large.free() } }
	os.write_file(path, large)!
	capped := service_log_tail(home, 'clock-sync', 1, '')!
	defer { unsafe { capped.free() } }
	assert capped.starts_with(sessioncore.service_log_header + sessioncore.service_log_omitted)
	assert capped.len == sessioncore.service_log_header.len + sessioncore.service_log_omitted.len
		+ sessioncore.service_log_bytes
	os.write_file(path, large + '\nretained\n')!
	newest := service_log_tail(home, 'clock-sync', 1, '')!
	defer { unsafe { newest.free() } }
	assert newest == sessioncore.service_log_header + 'retained\n'
}

fn require_log_refusal(home string, name string) {
	for format in ['', sessioncore.service_log_report_format, sessioncore.service_log_counts_format]! {
		if data := service_log_tail(home, name, 2, format) {
			unsafe { data.free() }
			assert false, 'unsafe or missing log accepted'
		}
	}
}

fn test_service_log_refuses_links_and_nonprivate_modes() ! {
	home := log_test_home()!
	defer { os.rmdir_all(home) or {} }
	logs := os.join_path(home, '.vinix-service-logs')
	path := os.join_path(logs, 'clock-sync.log')
	private := os.join_path(home, 'private-data')
	os.write_file(private, 'private account data')!
	os.chmod(private, 0o600)!
	require_log_refusal(home, 'clock-sync')
	os.symlink(private, path)!
	require_log_refusal(home, 'clock-sync')
	os.rm(path)!
	assert C.link(&char(private.str), &char(path.str)) == 0
	require_log_refusal(home, 'clock-sync')
	os.rm(path)!
	os.mkdir(path, mode: 0o700)!
	require_log_refusal(home, 'clock-sync')
	os.rmdir(path)!
	os.write_file(path, 'public data')!
	os.chmod(path, 0o640)!
	require_log_refusal(home, 'clock-sync')
	os.chmod(path, 0o600)!
	os.chmod(logs, 0o750)!
	require_log_refusal(home, 'clock-sync')
	os.chmod(logs, 0o700)!
	os.chmod(home, 0o770)!
	require_log_refusal(home, 'clock-sync')
	os.chmod(home, 0o700)!
	renamed := os.join_path(home, 'previous')
	os.rename(logs, renamed)!
	os.symlink(renamed, logs)!
	require_log_refusal(home, 'clock-sync')
}

fn test_service_log_broker_checks_names_limits_and_account_before_reading() ! {
	home := log_test_home()!
	defer { os.rmdir_all(home) or {} }
	path := os.join_path(home, '.vinix-service-logs', 'clock-sync.log')
	os.write_file(path, 'original\n')!
	os.chmod(path, 0o600)!
	mut daemon := &SessionDaemon{home: home}
	defer { unsafe { free(daemon) } }
	daemon.supervisor.count = 1
	daemon.supervisor.services[0].name.set('clock-sync')!
	uid := C.getuid()
	peer := sessionipc.SessionCredentials{pid: C.getpid(), uid: uid}
	request := 'service.logs\t636c6f636b2d73796e63\t31'
	report_request := request + '\t7265706f7274'
	count_request := request + '\t636f756e7473'
	for bad in ['service.logs\t2e2e2f636c6f636b2d73796e63\t31',
		'service.logs\t636c6f636b2d73796e63\t323031', 'service.logs\t636c6f636b2d73796e63',
		request + '\t6f74686572', report_request + '\t30', count_request + '\t30']! {
		if data := daemon.handle(peer, bad, false) {
			unsafe { data.free() }
			assert false, 'invalid log request accepted'
		}
	}
	other := sessionipc.SessionCredentials{pid: C.getpid(), uid: uid + 1}
	for query in [request, report_request, count_request]! {
		if data := daemon.handle(other, query, false) {
			unsafe { data.free() }
			assert false, 'other account reached the service logs'
		}
	}
	log := daemon.handle(peer, request, false)!
	defer { unsafe { log.free() } }
	assert log == sessioncore.service_log_header + 'original\n'
	structured := daemon.handle(peer, report_request, false)!
	defer { unsafe { structured.free() } }
	assert structured == sessioncore.service_log_report_header + '0\noriginal\n'
	counts := daemon.handle(peer, count_request, false)!
	defer { unsafe { counts.free() } }
	assert counts == sessioncore.service_log_counts_header + '0\t1\n'
	daemon.supervisor.count = 0
	for query in [request, report_request, count_request]! {
		if data := daemon.handle(peer, query, false) {
			unsafe { data.free() }
			assert false, 'removed service log exposed through broker'
		}
	}
}

fn test_service_log_report_separates_byte_cropping_from_service_text() {
	header := sessioncore.service_log_report_header
	sample := sessioncore.service_log_omitted + 'quoted "entry"\xff\n'
	full := format_service_log(sample.bytes(), 2, false, sessioncore.service_log_report_format)
	defer { unsafe { full.free() } }
	assert full == header + '0\n' + sessioncore.service_log_omitted + 'quoted "entry"\\xff\n'
	cropped := format_service_log(sample.bytes(), 2, true, sessioncore.service_log_report_format)
	defer { unsafe { cropped.free() } }
	assert cropped == header + '1\n' + sessioncore.service_log_omitted + 'quoted "entry"\\xff\n'
	last_line := format_service_log(sample.bytes(), 1, true, sessioncore.service_log_report_format)
	defer { unsafe { last_line.free() } }
	assert last_line == header + '0\nquoted "entry"\\xff\n'
}

fn expect_service_log_counts(sample string, lines int, cropped bool, expected string) {
	bytes := sample.bytes()
	defer { unsafe { bytes.free() } }
	counts := format_service_log(bytes, lines, cropped, sessioncore.service_log_counts_format)
	defer { unsafe { counts.free() } }
	assert counts == sessioncore.service_log_counts_header + expected
}

fn test_service_log_counts_match_the_selected_tail() {
	expect_service_log_counts('', 200, false, '0\t0\n')
	expect_service_log_counts('\n', 200, false, '0\t1\n')
	expect_service_log_counts('secret\n\npartial\xff', 2, false, '0\t2\n')
	expect_service_log_counts('secret\n\npartial\xff', 3, true, '1\t3\n')
	expect_service_log_counts('secret\n\npartial\xff', 2, true, '0\t2\n')
	expect_service_log_counts('private data\n', 1, true, '1\t1\n')
}
