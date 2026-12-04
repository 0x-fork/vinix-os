// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module diagnosticlog

import json2
import os

#include <stdlib.h>

fn C.mkdtemp(&char) &char

$if track_heap ? {
	#include "@VMODROOT/tools/tests/heap_tracker.h"
	fn C.vinix_heap_begin()
	fn C.vinix_heap_end() u64
}

fn private_home() !string {
	home := os.join_path(os.temp_dir(), 'vinix-diagnostics-XXXXXX')
	if isnil(C.mkdtemp(&char(home.str))) {
		return error('cannot create diagnostics fixture directory')
	}
	return os.real_path(home)
}

fn test_report_and_export_only_expose_allowlisted_data() {
	home := private_home()!
	defer { os.rmdir_all(home) or {} }
	journal := session(home)!
	assert journal.summary()!.events.len == 0
	crash := process_failure('private-project', 421, 11) or { panic('missing crash') }
	assert crash.kind == .process_crash && crash.value == 11
	failure := process_failure('private-project', 422, 5 << 8) or { panic('missing exit failure') }
	assert failure.kind == .process_failed && failure.value == 5
	assert process_failure('private-project', 423, 0) == none
	journal.append(crash)!
	journal.append(failure)!
	journal.append(crash)!
	journal.append(event(.process_crash, 'password="test-secret"', 421, 11)) or {
		assert err.msg() == 'invalid diagnostics event'
	}
	private := os.read_file(os.join_path(home, '.vinix-diagnostics', active_file))!
	assert private.contains('private-project') && private.contains('421')
	assert !private.contains('test-secret')
	summary := journal.summary()!
	assert summary.events == [Count{.process_crash, 2}, Count{.process_failed, 1}]
	public := json2.encode(summary)
	for sensitive in ['private-project', '421', '422', 'component', 'time', 'value', 'pid'] {
		assert !public.contains(sensitive)
	}
}

fn test_torn_and_invalid_rows_do_not_appear_in_snapshot() {
	home := private_home()!
	defer { os.rmdir_all(home) or {} }
	journal := session(home)!
	record := event(.boot_started, 'init', 0, 0)
	journal.append(record)!
	path := os.join_path(home, '.vinix-diagnostics', active_file)
	mut file := os.open_append(path)!
	file.write_string('{"component":"invalid","pid":0}\n')!
	file.write_string(json_line(record))! // Valid JSON, interrupted before newline.
	file.close()
	assert journal.summary()!.events == [Count{.boot_started, 1}]
	journal.append(event(.desktop_ready, 'desktop', 0, 2))!
	assert journal.summary()!.events == [Count{.boot_started, 1}, Count{.desktop_ready, 1}]
}

fn test_timeline_buckets_filter_one_boot_and_preserve_empty_intervals() ! {
	home := private_home()!
	defer { os.rmdir_all(home) or {} }
	journal := session(home)!
	old_boot := 'fedcba98-7654-4321-a234-56789abcdef0'
	boot := '00112233-4455-4677-8899-aabbccddeeff'
	base := Event{...event(.service_started, 'private-unit', 1529, 19), boot_id: boot, uptime_ms: 4049}
	journal.append(base)!
	dir := '${home}/.vinix-diagnostics'
	active := '${dir}/${active_file}'
	append_boot_status_fixture(active, base)!
	append_boot_status_fixture(active, Event{...base, uptime_ms: 4050})!
	append_boot_status_fixture(active, Event{...base, uptime_ms: 5049})!
	append_boot_status_fixture(active, Event{...base, boot_id: old_boot, uptime_ms: 4050})!
	os.rename(active, '${dir}/${previous_file}')!
	journal.append(base)!
	append_boot_status_fixture(active, Event{...base, kind: .service_exited, uptime_ms: 5050})!
	append_boot_status_fixture(active, Event{...base, kind: .service_exited, uptime_ms: 6050, component: 'other'})!
	append_boot_status_fixture(active, Event{...base, uptime_ms: 7050})!
	append_boot_status_fixture(active, Event{...base, boot_id: '', uptime_ms: 5050})!
	window := TimelineWindow{4050, 1000, 3}
	result := journal.timeline(window, boot_id: boot, component: 'private-unit')!
	defer { result.release() }
	assert json2.encode(result) == '{"version":1,"uptime_from_ms":4050,"bucket_ms":1000,"buckets":[[{"kind":"service_started","count":2}],[{"kind":"service_exited","count":1}],[]]}'
	previous := journal.timeline(window, previous_to_boot_id: boot, kind: .service_started)!
	defer { previous.release() }
	assert previous.buckets == [[Count{.service_started, 1}], [], []]
	if _ := journal.timeline(window) { assert false, 'accepted a timeline without a boot' }
	if _ := journal.timeline(window, boot_id: boot, uptime_to_ms: 4100) {
		assert false, 'accepted independent bounds that would change the timeline window'
	}
	comparison := journal.compare_timelines(window, old_boot, boot, component: 'private-unit')!
	defer { comparison.release() }
	assert json2.encode(comparison) == '{"version":1,"uptime_from_ms":4050,"bucket_ms":1000,"buckets":[[{"kind":"service_started","before":1,"after":2,"delta":1}],[{"kind":"service_exited","before":0,"after":1,"delta":1}],[]]}'
	reversed := journal.compare_timelines(window, boot, old_boot, kind: .service_exited)!
	defer { reversed.release() }
	assert reversed.buckets == [[], [BootEventComparison{.service_exited, 1, 0, -1}],
		[BootEventComparison{.service_exited, 1, 0, -1}]]
	empty := journal.compare_current_previous_timelines(window, boot, component: 'no-match')!
	defer { empty.release() }
	assert empty.buckets == [[], [], []]
	if _ := journal.compare_timelines(window, old_boot, '11111111-2222-4333-8444-555555555555',
		component: 'no-match') {
		assert false, 'accepted an absent boot with no matching records'
	} else {
		assert err.msg() == 'after boot is not retained in this diagnostics journal'
	}
}

fn test_repeated_timeline_reads_release_each_bucket() ! {
	$if track_heap ? {
		home := private_home()!
		defer { os.rmdir_all(home) or {} }
		journal := session(home)!
		boot := '00112233-4455-4677-8899-aabbccddeeff'
		base := Event{...event(.service_started, 'private-unit', 1529, 0), boot_id: boot, uptime_ms: 0}
		journal.append(base)!
		active := '${home}/.vinix-diagnostics/${active_file}'
		os.write_file(active, '${json_line(base)}\n${json_line(Event{...base, uptime_ms: 2000})}\n')!
		ignore_event := fn (_ Event) {}
		C.vinix_heap_begin()
		for _ in 0 .. 100 { journal.scan(ignore_event, boot_id: boot)! }
		parser_bytes := C.vinix_heap_end()
		C.vinix_heap_begin()
		for _ in 0 .. 100 {
			result := journal.timeline(TimelineWindow{0, 1000, 3}, boot_id: boot)!
			assert result.buckets.len == 3 && result.buckets[0].len == 1 && result.buckets[1].len == 0
			result.release()
		}
		retained := C.vinix_heap_end()
		assert retained <= parser_bytes, 'timeline retained ${retained} bytes, scan retained ${parser_bytes}'
	}
}

fn test_retention_counts_private_rows_and_distinguishes_absent_empty_and_torn_files() ! {
	home := private_home()!
	defer { os.rmdir_all(home) or {} }
	journal := session(home)!
	assert journal.retention()! == RetentionReport{}
	entry := Event{...event(.process_failed, 'retention-private-name', 18241, 87),
		boot_id: '00112233-4455-4677-8899-aabbccddeeff'}
	journal.append(entry)!
	previous := os.join_path(home, '.vinix-diagnostics', previous_file)
	active := os.join_path(home, '.vinix-diagnostics', active_file)
	os.write_file(previous, '')!
	os.chmod(previous, 0o600)!
	assert journal.retention()!.previous == RetentionFile{present: true}
	line := json_line(entry)
	old := '${line}\n${line}\n'
	captured := '${line}\n\n{"component":"rejected"}\n${'x'.repeat(record_limit)}\n${line}'
	os.write_file(previous, old)!
	os.write_file(active, captured)!
	report := journal.retention()!
	assert report.version == 1 && report.max_file_bytes == journal_limit
	assert report.previous == RetentionFile{present: true, bytes: old.len, records: 2}
	assert report.active == RetentionFile{present: true, bytes: captured.len, records: 1,
		ignored_lines: 3, incomplete_bytes: line.len}
	public := json2.encode(report)
	for private in [entry.component, entry.boot_id, entry.kind.str(), '18241', 'component', 'pid', 'uptime', 'time_unix'] {
		assert !public.contains(private)
	}
	os.chmod(active, 0o644)!
	if _ := journal.retention() {
		assert false, 'accepted an exposed journal file'
	}
}

fn test_retention_scan_uses_the_original_byte_bounds_through_append_and_rotation() ! {
	home := private_home()!
	defer { os.rmdir_all(home) or {} }
	journal := session(home)!
	entry := event(.boot_started, 'init', 0, 0)
	journal.append(entry)!
	files := journal.files()!
	defer {
		files[0].close()
		files[1].close()
	}
	journal.append(entry)!
	active := os.join_path(home, '.vinix-diagnostics', active_file)
	previous := os.join_path(home, '.vinix-diagnostics', previous_file)
	os.mv(active, previous)!
	journal.append(entry)!
	assert retention_for_file(files[0])! == RetentionFile{}
	assert retention_for_file(files[1])! == RetentionFile{present: true, bytes: files[1].size, records: 1}
	report := journal.retention()!
	assert report.previous.records == 2 && report.active.records == 1
}

fn test_repeated_retention_reports_release_record_buffers() {
	$if track_heap ? {
		home := private_home()!
		defer { os.rmdir_all(home) or {} }
		journal := session(home)!
		entry := event(.service_started, 'private-retained', 1122, 0)
		journal.append(entry)!
		line := json_line(entry)
		previous := os.join_path(home, '.vinix-diagnostics', previous_file)
		os.write_file(previous, '${line}\n{malformed}\n')!
		os.chmod(previous, 0o600)!
		ignore := fn (_ Event) {}
		C.vinix_heap_begin()
		for _ in 0 .. 100 {
			journal.scan(ignore)!
		}
		parser_bytes := C.vinix_heap_end()
		C.vinix_heap_begin()
		for _ in 0 .. 100 {
			report := journal.retention()!
			assert report.previous.records == 1 && report.previous.ignored_lines == 1
			assert report.active.records == 1
		}
		retained := C.vinix_heap_end()
		assert retained <= parser_bytes, 'retention report retained ${retained} bytes, scan retained ${parser_bytes}'
	}
}

fn test_boot_filter_keeps_legacy_rows_available_and_export_private() {
	home := private_home()!
	defer { os.rmdir_all(home) or {} }
	journal := session(home)!
	journal.append(event(.boot_started, 'initial', 0, 0))!
	current := '00112233-4455-4677-8899-aabbccddeeff'
	older := 'fedcba98-7654-4321-a234-56789abcdef0'
	path := os.join_path(home, '.vinix-diagnostics', active_file)
	legacy := event(.desktop_timeout, 'legacy', 0, 45)
	prior := Event{ ...event(.process_failed, 'private-previous', 211, 7), boot_id: older }
	live := Event{ ...event(.desktop_ready, 'private-current', 311, 1), boot_id: current }
	os.write_file(path, '${json_line(prior)}\n${json_line(legacy)}\n${json_line(live)}\n')!
	assert live.boot_id == json2.decode[Event](json_line(live))!.boot_id
	assert json2.decode[Event](json_line(legacy))!.boot_id == ''
	assert journal.summary()!.events == [Count{.desktop_ready, 1}, Count{.desktop_timeout, 1},
		Count{.process_failed, 1}]
	filtered := journal.summary(boot_id: current)!
	assert filtered.events == [Count{.desktop_ready, 1}]
	assert !json2.encode(filtered).contains(current) && !json2.encode(filtered).contains('boot_id')
	assert journal.summary(boot_id: older)!.events == [Count{.process_failed, 1}]
	assert journal.summary(kind: .process_failed)!.events == [Count{.process_failed, 1}]
	assert journal.summary(component: 'legacy')!.events == [Count{.desktop_timeout, 1}]
	assert journal.summary(boot_id: current, component: 'private-current', kind: .desktop_ready)!.events == filtered.events
	assert journal.summary(component: 'private-current', kind: .process_failed)!.events.len == 0
	assert journal.summary(boot_id: older, component: 'private-current')!.events.len == 0
	if _ := journal.summary(boot_id: 'forged') { assert false }
	if _ := journal.summary(component: 'private/current') { assert false }
	assert json_line(Event{ ...live, boot_id: 'forged' }) == ''
}

fn append_boot_status_fixture(path string, entry Event) ! {
	mut file := os.open_append(path)!
	defer { file.close() }
	file.write_string(json_line(entry) + '\n')!
}

fn test_boot_status_uses_one_boot_and_the_latest_retained_probe_attempt() ! {
	home := private_home()!
	defer { os.rmdir_all(home) or {} }
	journal := session(home)!
	live := '00112233-4455-4677-8899-aabbccddeeff'
	earlier := 'fedcba98-7654-4321-a234-56789abcdef0'
	assert journal.boot_status(live, false)! == BootStatus{}
	if _ := journal.boot_status(live.to_upper(), false) {
		assert false, 'accepted a non-canonical boot identifier'
	}
	start := Event{...event(.boot_started, 'init', 0, 0), boot_id: live}
	missed := Event{...event(.desktop_timeout, 'desktop', 0, 45), boot_id: live}
	unknown := Event{...event(.desktop_probe_unavailable, 'desktop', 0, 45), boot_id: earlier}
	ready := Event{...event(.desktop_ready, 'desktop', 0, 52), boot_id: live}
	journal.append(event(.service_started, 'other', 0, 0))!
	active_path := os.join_path(home, '.vinix-diagnostics', active_file)
	for entry in [unknown, start, missed] {
		append_boot_status_fixture(active_path, entry)!
	}
	old_path := os.join_path(home, '.vinix-diagnostics', previous_file)
	os.mv(active_path, old_path)!
	journal.append(event(.service_started, 'other', 0, 0))!
	append_boot_status_fixture(active_path, Event{...ready, component: 'fake-probe'})!
	append_boot_status_fixture(active_path, Event{...ready, pid: 2391})!
	after_rotation := journal.boot_status(live, false)!
	assert after_rotation == BootStatus{
		state: .deadline_exceeded
		start_retained: true
		elapsed_seconds: 45
		deadline_misses: 1
	}, '${after_rotation}'
	assert journal.boot_status(live, true)! == BootStatus{
		state: .probe_unavailable
		elapsed_seconds: 45
		unavailable_checks: 1
	}
	append_boot_status_fixture(active_path, ready)!
	append_boot_status_fixture(active_path, Event{...missed, value: 90})!
	assert journal.boot_status(live, false)! == BootStatus{
		state: .ready
		start_retained: true
		elapsed_seconds: 52
		deadline_misses: 1
	}
	append_boot_status_fixture(active_path, start)!
	assert journal.boot_status(live, false)! == BootStatus{
		state: .started
		start_retained: true
	}
}

fn test_boot_status_releases_the_retained_snapshot_on_repeated_reads() ! {
	$if track_heap ? {
		home := private_home()!
		defer { os.rmdir_all(home) or {} }
		journal := session(home)!
		boot_id := '00112233-4455-4677-8899-aabbccddeeff'
		journal.append(event(.service_started, 'other', 0, 0))!
		active_path := os.join_path(home, '.vinix-diagnostics', active_file)
		append_boot_status_fixture(active_path, Event{...event(.desktop_ready, 'desktop', 0, 2), boot_id: boot_id})!
		ignore := fn (_ Event) {}
		C.vinix_heap_begin()
		for _ in 0 .. 100 {
			journal.scan(ignore, boot_id: boot_id)!
		}
		parser_bytes := C.vinix_heap_end()
		C.vinix_heap_begin()
		for _ in 0 .. 100 {
			report := journal.boot_status(boot_id, false)!
			assert report.state == .ready && (report.elapsed_seconds or { -1 }) == 2
		}
		retained := C.vinix_heap_end()
		assert retained <= parser_bytes, 'boot status retained ${retained} bytes, scan retained ${parser_bytes}'
	}
}

fn test_boot_status_comparison_uses_one_snapshot_for_both_probe_attempts() ! {
	home := private_home()!
	defer { os.rmdir_all(home) or {} }
	journal := session(home)!
	current := '00112233-4455-4677-8899-aabbccddeeff'
	previous := 'fedcba98-7654-4321-a234-56789abcdef0'
	other := '11111111-2222-4333-8444-555555555555'
	missing := 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee'
	active := os.join_path(home, '.vinix-diagnostics', active_file)
	rotated := os.join_path(home, '.vinix-diagnostics', previous_file)
	journal.append(event(.service_started, 'other', 0, 0))!
	os.write_file(active, '')!
	append_boot_status_fixture(active, Event{...event(.desktop_timeout, 'desktop', 0, 45), boot_id: previous})!
	os.mv(active, rotated)!
	os.write_file(active, '')!
	os.chmod(active, 0o600)!
	append_boot_status_fixture(active, Event{...event(.boot_started, 'init', 0, 0), boot_id: current})!
	append_boot_status_fixture(active, Event{...event(.desktop_ready, 'desktop', 0, 52), boot_id: current})!
	files := journal.files()!
	defer {
		files[0].close()
		files[1].close()
	}
	append_boot_status_fixture(active, Event{...event(.desktop_ready, 'desktop', 0, 40), boot_id: other})!
	append_boot_status_fixture(active, Event{...event(.boot_started, 'init', 0, 0), boot_id: current})!
	os.mv(active, rotated)!
	os.write_file(active, '')!
	os.chmod(active, 0o600)!
	frozen := compare_boot_status_snapshot(files, '', current)!
	assert frozen == BootStatusComparison{
		before: BootStatus{state: .deadline_exceeded, elapsed_seconds: 45, deadline_misses: 1}
		after:  BootStatus{state: .ready, start_retained: true, elapsed_seconds: 52}
	}
	assert journal.compare_current_previous_boot_status(current)! == BootStatusComparison{
		before: BootStatus{state: .ready, elapsed_seconds: 40}
		after:  BootStatus{state: .started, start_retained: true}
	}
	append_boot_status_fixture(active, Event{...event(.desktop_ready, 'desktop', 0, 28), boot_id: current})!
	paired := journal.compare_boot_status(other, current)!
	assert paired.ready_elapsed_delta_seconds == ?i64(-12)
	assert paired == journal.compare_current_previous_boot_status(current)!
	assert journal.compare_boot_status(current, other)!.ready_elapsed_delta_seconds == ?i64(12)
	for pair in [[missing, current], [current, missing], [current, current], [other, 'invalid']] {
		if _ := journal.compare_boot_status(pair[0], pair[1]) {
			assert false, 'accepted an invalid or unretained boot pair'
		}
	}
	append_boot_status_fixture(active, Event{...event(.service_started, 'private-boot-service', 120, 0), boot_id: missing})!
	without_probe := journal.compare_current_previous_boot_status(current)!
	assert without_probe.before == BootStatus{}
	assert without_probe.after == paired.after
	assert without_probe.ready_elapsed_delta_seconds == none
}

fn test_boot_status_comparison_releases_selected_records_on_repeated_reads() ! {
	$if track_heap ? {
		home := private_home()!
		defer { os.rmdir_all(home) or {} }
		journal := session(home)!
		current := '00112233-4455-4677-8899-aabbccddeeff'
		previous := 'fedcba98-7654-4321-a234-56789abcdef0'
		journal.append(event(.service_started, 'other', 0, 0))!
		active := os.join_path(home, '.vinix-diagnostics', active_file)
		os.write_file(active, '')!
		append_boot_status_fixture(active, Event{...event(.desktop_ready, 'desktop', 0, 24), boot_id: previous})!
		append_boot_status_fixture(active, Event{...event(.desktop_ready, 'desktop', 0, 29), boot_id: current})!
		ignore := fn (_ Event) {}
		C.vinix_heap_begin()
		for _ in 0 .. 100 {
			journal.scan(ignore)!
			journal.tail(2, ignore)!
		}
		parser_bytes := C.vinix_heap_end()
		C.vinix_heap_begin()
		for _ in 0 .. 100 {
			report := journal.compare_current_previous_boot_status(current)!
			assert report.ready_elapsed_delta_seconds == ?i64(5)
		}
		retained := C.vinix_heap_end()
		assert retained <= parser_bytes, 'boot status comparison retained ${retained} bytes, parser baseline ${parser_bytes}'
	}
}

fn test_boot_status_history_limits_and_resolves_boots_from_one_snapshot() ! {
	home := private_home()!
	defer { os.rmdir_all(home) or {} }
	journal := session(home)!
	empty := journal.boot_status_history(1)!
	defer { empty.release() }
	assert empty.boots.len == 0
	for limit in [-1, 0, max_boot_status_history + 1] {
		if rejected := journal.boot_status_history(limit) {
			rejected.release()
			assert false, 'accepted an invalid boot history limit'
		}
	}
	current := '00112233-4455-4677-8899-aabbccddeeff'
	previous := 'fedcba98-7654-4321-a234-56789abcdef0'
	unmeasured := '11111111-2222-4333-8444-555555555555'
	unfinished := 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee'
	active := os.join_path(home, '.vinix-diagnostics', active_file)
	rotated := os.join_path(home, '.vinix-diagnostics', previous_file)
	start := Event{...event(.boot_started, 'init', 0, 0), boot_id: current}
	journal.append(event(.service_started, 'fixture', 0, 0))!
	os.write_file(active, '')!
	append_boot_status_fixture(active, start)!
	append_boot_status_fixture(active, Event{...event(.desktop_timeout, 'desktop', 0, 45), boot_id: current})!
	append_boot_status_fixture(active, Event{...event(.desktop_timeout, 'desktop', 0, 46), boot_id: previous})!
	os.mv(active, rotated)!
	os.write_file(active, '')!
	os.chmod(active, 0o600)!
	append_boot_status_fixture(active, Event{...event(.service_started, 'private-service', 123, 0), boot_id: unmeasured})!
	append_boot_status_fixture(active, Event{...event(.desktop_ready, 'desktop', 0, 57), boot_id: current})!
	append_boot_status_fixture(active, Event{...event(.desktop_ready, 'desktop', 0, 20), boot_id: ''})!
	mut tail := os.open_append(active)!
	tail.write_string(json_line(Event{...event(.desktop_ready, 'desktop', 0, 21), boot_id: unfinished}))!
	tail.close()
	files := journal.files()!
	defer {
		files[0].close()
		files[1].close()
	}
	mut finish := os.open_append(active)!
	finish.write_string('\n')!
	finish.close()
	os.mv(active, rotated)!
	os.write_file(active, '')!
	os.chmod(active, 0o600)!
	append_boot_status_fixture(active, start)!
	frozen := boot_status_history_snapshot(files, 2)!
	defer { frozen.release() }
	assert frozen.boots == [BootStatusEntry{
		boot_id: current
		status: BootStatus{state: .ready, start_retained: true, elapsed_seconds: 57, deadline_misses: 1}
	}, BootStatusEntry{boot_id: unmeasured}]
	assert frozen.counts() == BootStatusCounts{boots: 2, ready: 1, no_probe_records: 1, deadline_misses: 1}
	older := boot_status_history_snapshot(files, max_boot_status_history)!
	defer { older.release() }
	assert older.boots.len == 3
	assert older.boots[2] == BootStatusEntry{
		boot_id: previous
		status: BootStatus{state: .deadline_exceeded, elapsed_seconds: 46, deadline_misses: 1}
	}
	latest := journal.boot_status_history(2)!
	defer { latest.release() }
	assert latest.boots == [BootStatusEntry{
		boot_id: current
		status: BootStatus{state: .started, start_retained: true}
	}, BootStatusEntry{boot_id: unfinished, status: BootStatus{state: .ready, elapsed_seconds: 21}}]
	assert latest.counts() == BootStatusCounts{boots: 2, started: 1, ready: 1}
}

fn test_boot_status_counts_cover_each_outcome_without_rows_or_timings() {
	history := BootStatusHistory{boots: [
		BootStatusEntry{boot_id: 'private-boot'},
		BootStatusEntry{status: BootStatus{state: .started, start_retained: true}},
		BootStatusEntry{status: BootStatus{state: .deadline_exceeded, deadline_misses: 3, elapsed_seconds: 47}},
		BootStatusEntry{status: BootStatus{state: .probe_unavailable, unavailable_checks: 2, elapsed_seconds: 49}},
		BootStatusEntry{status: BootStatus{state: .ready, deadline_misses: 1, unavailable_checks: 1, elapsed_seconds: 51}},
	]}
	assert json2.encode(history.counts()) == '{"version":1,"boots":5,"no_probe_records":1,"started":1,"deadline_exceeded":1,"probe_unavailable":1,"ready":1,"deadline_misses":4,"unavailable_checks":3}'
	assert BootStatusHistory{}.counts() == BootStatusCounts{}
}

fn test_boot_status_history_releases_its_snapshots_and_results() ! {
	$if track_heap ? {
		home := private_home()!
		defer { os.rmdir_all(home) or {} }
		journal := session(home)!
		older := 'fedcba98-7654-4321-a234-56789abcdef0'
		latest := '00112233-4455-4677-8899-aabbccddeeff'
		journal.append(event(.service_started, 'fixture', 0, 0))!
		active := os.join_path(home, '.vinix-diagnostics', active_file)
		os.write_file(active, '')!
		append_boot_status_fixture(active, Event{...event(.desktop_timeout, 'desktop', 0, 45), boot_id: older})!
		append_boot_status_fixture(active, Event{...event(.desktop_ready, 'desktop', 0, 20), boot_id: latest})!
		ignore := fn (_ Event) {}
		C.vinix_heap_begin()
		for _ in 0 .. 100 {
			journal.scan(ignore)!
			journal.tail(2, ignore)!
		}
		parser_bytes := C.vinix_heap_end()
		C.vinix_heap_begin()
		for _ in 0 .. 100 {
			history := journal.boot_status_history(2)!
			assert history.counts() == BootStatusCounts{boots: 2, deadline_exceeded: 1, ready: 1, deadline_misses: 1}
			history.release()
		}
		retained := C.vinix_heap_end()
		assert retained <= parser_bytes, 'boot status history retained ${retained} bytes, parser baseline ${parser_bytes}'
	}
}

fn test_boot_inventory_groups_retained_records_and_counts_untagged_rows() ! {
	home := private_home()!
	defer { os.rmdir_all(home) or {} }
	journal := session(home)!
	empty := journal.boot_inventory()!
	defer { empty.release() }
	assert empty.boots.len == 0 && empty.untagged_records == 0
	base := event(.process_failed, 'private-project', 1234, 7)
	journal.append(base)!
	older := 'fedcba98-7654-4321-a234-56789abcdef0'
	newer := '00112233-4455-4677-8899-aabbccddeeff'
	previous := '${home}/.vinix-diagnostics/${previous_file}'
	active := '${home}/.vinix-diagnostics/${active_file}'
	old_line := json_line(Event{...base, boot_id: older, uptime_ms: 900})
	new_line := json_line(Event{
		...event(.desktop_ready, 'another-project', 4321, 0)
		boot_id: newer
		uptime_ms: 10
	})
	untagged := json_line(base)
	os.write_file(previous, '${old_line}\n${untagged}\n${new_line}\n')!
	os.chmod(previous, 0o600)!
	os.write_file(active, '${new_line}\n{"boot_id":"bogus"}\n${old_line}\n${new_line}')!
	inventory := journal.boot_inventory()!
	defer { inventory.release() }
	assert json2.encode(inventory) == '{"version":1,"boots":[{"boot_id":"${older}","records":2},{"boot_id":"${newer}","records":2}],"untagged_records":1}'
	by_kind := journal.boot_inventory(kind: .process_failed)!
	defer { by_kind.release() }
	assert by_kind.boots == [BootCount{older, 2}]
	assert by_kind.untagged_records == 1
	by_component := journal.boot_inventory(component: 'another-project')!
	defer { by_component.release() }
	assert by_component.boots == [BootCount{newer, 2}]
	assert by_component.untagged_records == 0
	combined := journal.boot_inventory(kind: .desktop_ready, component: 'another-project')!
	defer { combined.release() }
	assert combined.boots == by_component.boots && combined.untagged_records == 0
	no_match := journal.boot_inventory(kind: .process_failed, component: 'another-project')!
	defer { no_match.release() }
	assert no_match.boots.len == 0 && no_match.untagged_records == 0
}

fn test_boot_comparison_counts_only_selected_records_across_the_snapshot() ! {
	home := private_home()!
	defer { os.rmdir_all(home) or {} }
	journal := session(home)!
	before := 'fedcba98-7654-4321-a234-56789abcdef0'
	after := '00112233-4455-4677-8899-aabbccddeeff'
	other := '11111111-2222-4333-8444-555555555555'
	base := event(.service_started, 'private-service', 1122, 0)
	journal.append(base)!
	previous := '${home}/.vinix-diagnostics/${previous_file}'
	active := '${home}/.vinix-diagnostics/${active_file}'
	old_line := json_line(Event{...base, boot_id: before, time_unix: 100, uptime_ms: 100})
	new_line := json_line(Event{...base, boot_id: after, time_unix: 200, uptime_ms: 200})
	failed := json_line(Event{...base, kind: .process_failed, boot_id: after, component: 'private-other'})
	unrelated := json_line(Event{...base, boot_id: other})
	os.write_file(previous, '${old_line}\n${json_line(base)}\n')!
	os.chmod(previous, 0o600)!
	os.write_file(active, '${old_line}\n${new_line}\n${failed}\n{"boot_id":"forged"}\n${unrelated}')!
	comparison := journal.compare_boots(before, after)!
	defer { unsafe { comparison.events.free() } }
	assert json2.encode(comparison) == '{"version":1,"events":[{"kind":"process_failed","before":0,"after":1,"delta":1},{"kind":"service_started","before":2,"after":1,"delta":-1}]}'
	filtered := journal.compare_boots(after, before, kind: .service_started, component: 'private-service')!
	defer { unsafe { filtered.events.free() } }
	assert filtered.events == [BootEventComparison{.service_started, 1, 2, 1}]
	empty := journal.compare_boots(before, after, kind: .service_started, component: 'private-other')!
	defer { unsafe { empty.events.free() } }
	assert json2.encode(empty) == '{"version":1,"events":[]}'
	window := ScanOptions{kind: .service_started, component: 'private-service', uptime_from_ms: 100,
		uptime_to_ms: 200}
	both_bounds := journal.compare_boots(before, after, window)!
	defer { unsafe { both_bounds.events.free() } }
	assert both_bounds.events == [BootEventComparison{.service_started, 2, 1, -1}]
	upper_only := journal.compare_boots(before, after, ScanOptions{...window, uptime_from_ms: none,
		uptime_to_ms: 100})!
	defer { unsafe { upper_only.events.free() } }
	assert upper_only.events == [BootEventComparison{.service_started, 2, 0, -2}]
	lower_only := journal.compare_boots(before, after, ScanOptions{...window, uptime_from_ms: 200,
		uptime_to_ms: none})!
	defer { unsafe { lower_only.events.free() } }
	assert lower_only.events == [BootEventComparison{.service_started, 0, 1, 1}]
	outside := journal.compare_boots(before, after, ScanOptions{...window, uptime_from_ms: 101,
		uptime_to_ms: 199})!
	defer { unsafe { outside.events.free() } }
	assert outside.events.len == 0
	if _ := journal.compare_boots(other, after, component: 'private-other') {
		assert false, 'an uncommitted record was accepted as a retained before boot'
	} else {
		assert err.msg() == 'before boot is not retained in this diagnostics journal'
	}
	if _ := journal.compare_boots(before, other, kind: .process_failed) {
		assert false, 'an uncommitted record was accepted as a retained after boot'
	} else {
		assert err.msg() == 'after boot is not retained in this diagnostics journal'
	}
	for options in [ScanOptions{boot_id: after}, ScanOptions{previous_to_boot_id: after},
		ScanOptions{uptime_from_ms: -1}, ScanOptions{uptime_to_ms: -1},
		ScanOptions{uptime_from_ms: 200, uptime_to_ms: 100}] {
		if _ := journal.compare_boots(before, after, options) {
			assert false, 'accepted an additional boot selector or invalid uptime bounds'
		}
	}
}

fn test_boot_comparison_keeps_both_counts_in_the_open_snapshot() ! {
	home := private_home()!
	defer { os.rmdir_all(home) or {} }
	journal := session(home)!
	before := 'fedcba98-7654-4321-a234-56789abcdef0'
	after := '00112233-4455-4677-8899-aabbccddeeff'
	newer := '11111111-2222-4333-8444-555555555555'
	base := Event{...event(.service_started, 'private-service', 1122, 0), uptime_ms: 500}
	journal.append(base)!
	previous := '${home}/.vinix-diagnostics/${previous_file}'
	active := '${home}/.vinix-diagnostics/${active_file}'
	old_line := json_line(Event{...base, boot_id: before})
	new_line := json_line(Event{...base, boot_id: after})
	newer_line := json_line(Event{...base, boot_id: newer, kind: .desktop_ready})
	os.write_file(previous, '${old_line}\n')!
	os.chmod(previous, 0o600)!
	os.write_file(active, '${new_line}\n')!
	files := journal.files()!
	defer {
		files[0].close()
		files[1].close()
	}
	mut writer := os.open_append(active)!
	writer.write_string('${new_line}\n${old_line}\n${newer_line}\n')!
	writer.close()
	os.mv(active, previous)!
	os.write_file(active, '${new_line}\n')!
	os.chmod(active, 0o600)!
	frozen := compare_boot_snapshot(files, before, after, ScanOptions{})!
	defer { unsafe { frozen.events.free() } }
	frozen_auto := compare_boot_snapshot(files, '', after, ScanOptions{})!
	defer { unsafe { frozen_auto.events.free() } }
	live := journal.compare_boots(before, after)!
	defer { unsafe { live.events.free() } }
	live_auto := journal.compare_current_previous_boots(after)!
	defer { unsafe { live_auto.events.free() } }
	live_explicit := journal.compare_boots(newer, after)!
	defer { unsafe { live_explicit.events.free() } }
	assert frozen.events == [BootEventComparison{.service_started, 1, 1, 0}]
	assert frozen_auto.events == frozen.events
	assert live.events == [BootEventComparison{.service_started, 1, 3, 2}]
	assert live_auto.events != live.events && live_auto.events == live_explicit.events
	window := TimelineWindow{0, 1000, 2}
	bounded := window.scan_options(ScanOptions{})!
	frozen_timelines := compare_timeline_snapshot(files, window, '', after, bounded)!
	defer { frozen_timelines.release() }
	live_timelines := journal.compare_current_previous_timelines(window, after)!
	defer { live_timelines.release() }
	assert frozen_timelines.buckets == [frozen.events, []]
	assert live_timelines.buckets == [live_auto.events, []]
}

fn test_previous_boot_selects_by_retention_before_filters() ! {
	home := private_home()!
	defer { os.rmdir_all(home) or {} }
	journal := session(home)!
	base := event(.service_started, 'private-service', 1122, 0)
	journal.append(base)!
	current := '00112233-4455-4677-8899-aabbccddeeff'
	prior := 'fedcba98-7654-4321-a234-56789abcdef0'
	older := '11111111-2222-4333-8444-555555555555'
	legacy := json_line(base)
	old_line := json_line(Event{...base, boot_id: older, time_unix: 300, uptime_ms: 20,
		component: 'older-only'})
	first := json_line(Event{...base, boot_id: prior, time_unix: 200, uptime_ms: 10})
	second := json_line(Event{...base, boot_id: prior, time_unix: 100, uptime_ms: 20})
	current_line := json_line(Event{...base, boot_id: current, uptime_ms: 20})
	previous := '${home}/.vinix-diagnostics/${previous_file}'
	active := '${home}/.vinix-diagnostics/${active_file}'
	os.write_file(previous, '${old_line}\n${first}\n')!
	os.chmod(previous, 0o600)!
	os.write_file(active, '${second}\n${current_line}\n${legacy}\n{"boot_id":"bogus"}\n${old_line}')!
	assert journal.summary(previous_to_boot_id: current)!.events == [Count{.service_started, 2}]
	assert journal.summary(previous_to_boot_id: current, component: 'older-only')!.events.len == 0
	assert journal.summary(previous_to_boot_id: current, uptime_from_ms: 20, uptime_to_ms: 20)!.events == [Count{.service_started, 1}]
	comparison := journal.compare_current_previous_boots(current, kind: .service_started,
		uptime_from_ms: 20, uptime_to_ms: 20)!
	defer { unsafe { comparison.events.free() } }
	assert comparison.events == [BootEventComparison{.service_started, 1, 1, 0}]
	filtered := journal.compare_current_previous_boots(current, component: 'older-only')!
	defer { unsafe { filtered.events.free() } }
	assert filtered.events.len == 0
	for options in [ScanOptions{boot_id: prior}, ScanOptions{previous_to_boot_id: prior},
		ScanOptions{uptime_from_ms: 20, uptime_to_ms: 19}] {
		if _ := journal.compare_current_previous_boots(current, options) {
			assert false, 'accepted invalid automatic comparison options'
		}
	}
	if _ := journal.compare_current_previous_boots('invalid') {
		assert false, 'accepted invalid current boot identifier'
	}
	last := journal.tail_records(1, previous_to_boot_id: current)!
	defer { release_tail(last) }
	assert last.len == 1 && json_line(last[0]) == second
	assert journal.summary_recent(1, previous_to_boot_id: current)!.events == [Count{.service_started, 1}]
	assert journal.summary(previous_to_boot_id: prior)!.events == [Count{.service_started, 1}]
	for options in [ScanOptions{boot_id: prior, previous_to_boot_id: current},
		ScanOptions{previous_to_boot_id: 'invalid'}] {
		if _ := journal.summary(options) { assert false, 'accepted invalid previous boot filter' }
	}
}

fn test_previous_boot_resolution_keeps_its_open_snapshot() ! {
	home := private_home()!
	defer { os.rmdir_all(home) or {} }
	journal := session(home)!
	base := event(.service_started, 'private-service', 1122, 0)
	current := '00112233-4455-4677-8899-aabbccddeeff'
	prior := 'fedcba98-7654-4321-a234-56789abcdef0'
	newer := '11111111-2222-4333-8444-555555555555'
	if _ := journal.summary(previous_to_boot_id: current) {
		assert false, 'an empty journal does not identify a previous boot'
	} else {
		assert err.msg() == 'no previous boot is retained in this diagnostics journal'
	}
	journal.append(base)!
	active := '${home}/.vinix-diagnostics/${active_file}'
	previous := '${home}/.vinix-diagnostics/${previous_file}'
	os.write_file(active, '${json_line(Event{...base, boot_id: current})}\n${json_line(base)}\n')!
	if _ := journal.summary(previous_to_boot_id: current) {
		assert false, 'current and untagged records do not identify a previous boot'
	}
	if _ := journal.compare_current_previous_boots(current) {
		assert false, 'current and untagged records do not identify a previous comparison boot'
	} else {
		assert err.msg() == 'no previous boot is retained in this diagnostics journal'
	}
	os.write_file(active, '${json_line(Event{...base, boot_id: prior})}\n')!
	if _ := journal.compare_current_previous_boots(current, component: 'no-match') {
		assert false, 'a previous boot alone cannot stand in for the missing current boot'
	} else {
		assert err.msg() == 'after boot is not retained in this diagnostics journal'
	}
	files := journal.files()!
	defer { files[0].close() }
	defer { files[1].close() }
	mut writer := os.open_append(active)!
	writer.write_string('${json_line(Event{...base, boot_id: newer})}\n')!
	writer.close()
	os.mv(active, previous)!
	options := ScanOptions{previous_to_boot_id: current}
	selected := options.resolve_retained_boot(files)!
	defer { unsafe { selected.boot_id.free() } }
	assert selected.boot_id == prior
	assert journal.summary(previous_to_boot_id: current)!.events == [Count{.service_started, 1}]
	last := journal.tail_records(1, options)!
	defer { release_tail(last) }
	assert last.len == 1 && last[0].boot_id == newer
}

fn test_uptime_bounds_are_inclusive_and_boot_scoped() ! {
	home := private_home()!
	defer { os.rmdir_all(home) or {} }
	journal := session(home)!
	journal.append(event(.boot_started, 'init', 0, 0))!
	boot := '00112233-4455-4677-8899-aabbccddeeff'
	older := 'fedcba98-7654-4321-a234-56789abcdef0'
	path := os.join_path(home, '.vinix-diagnostics', active_file)
	base := event(.service_started, 'private-unit', 711, 0)
	mut records := []string{}
	for uptime in [i64(0), 19, 20, 30, 31, max_i64]! {
		records << json_line(Event{ ...base, boot_id: boot, uptime_ms: uptime })
	}
	records << json_line(Event{ ...base, boot_id: older, uptime_ms: 20 })
	records << json_line(Event{ ...base, uptime_ms: 20 })
	os.write_file(path, records.join('\n') + '\n')!
	assert journal.summary(boot_id: boot, uptime_from_ms: 20, uptime_to_ms: 30)!.events == [Count{.service_started, 2}]
	assert journal.summary(boot_id: boot, uptime_to_ms: 0)!.events == [Count{.service_started, 1}]
	assert journal.summary(boot_id: boot, uptime_from_ms: max_i64)!.events == [Count{.service_started, 1}]
	assert journal.summary(boot_id: boot, uptime_from_ms: 21, uptime_to_ms: 29)!.events.len == 0
	for options in [ScanOptions{uptime_from_ms: 0}, ScanOptions{boot_id: boot, uptime_to_ms: -1},
		ScanOptions{boot_id: boot, uptime_from_ms: -1}, ScanOptions{boot_id: boot, uptime_from_ms: 30, uptime_to_ms: 20}] {
		if _ := journal.summary(options) { assert false, 'accepted invalid uptime bounds' }
	}
}

struct TailPids {
mut:
	values []int
}

fn test_tail_selects_matching_records_across_both_files_in_retention_order() ! {
	home := private_home()!
	defer { os.rmdir_all(home) or {} }
	journal := session(home)!
	mut pids := &TailPids{}
	visit := fn [mut pids] (e Event) {
		pids.values << e.pid
	}
	journal.tail(max_tail_records, visit)!
	assert pids.values.len == 0
	assert journal.summary_recent(max_tail_records)!.events.len == 0
	for count in [0, -1, max_tail_records + 1] {
		if _ := journal.tail(count, visit) { assert false, 'accepted invalid tail count' }
		if _ := journal.summary_recent(count) { assert false, 'accepted invalid recent export count' }
	}

	journal.append(event(.boot_started, 'init', 0, 0))!
	dir := os.join_path(home, '.vinix-diagnostics')
	previous := os.join_path(dir, previous_file)
	active := os.join_path(dir, active_file)
	boot := '00112233-4455-4677-8899-aabbccddeeff'
	base := Event{ ...event(.service_started, 'private-unit', 90, 0), boot_id: boot, uptime_ms: 500 }
	first := Event{ ...base, pid: 31, uptime_ms: 250 }
	second := Event{ ...base, pid: 86, uptime_ms: 200 }
	other_boot := Event{ ...second, pid: 77, boot_id: 'fedcba98-7654-4321-a234-56789abcdef0' }
	latest := Event{ ...base, pid: 5, uptime_ms: 300 }
	other_component := Event{ ...latest, component: 'other-unit' }
	other_kind := Event{ ...latest, kind: .service_exited }
	os.write_file(previous, '${json_line(base)}\n${json_line(first)}\n${json_line(second)}\n${json_line(other_boot)}\n')!
	os.chmod(previous, 0o600)!
	os.write_file(active, '${json_line(latest)}\n${json_line(other_component)}\n${json_line(other_kind)}\n{}\n${json_line(first)}')!

	options := ScanOptions{ boot_id: boot, component: base.component, kind: base.kind,
		uptime_from_ms: 200, uptime_to_ms: 300 }
	journal.tail(2, visit, options)!
	assert pids.values == [86, 5]
	pids.values.clear()
	journal.tail(1, visit, options)!
	assert pids.values == [5]
	pids.values.clear()
	journal.tail(max_tail_records, visit, options)!
	assert pids.values == [31, 86, 5]
	mixed := journal.summary_recent(3, ScanOptions{ ...options, kind: none })!
	assert json2.encode(mixed) == '{"version":1,"events":[{"kind":"service_started","count":2},{"kind":"service_exited","count":1}]}'
	assert journal.summary_recent(2, options)!.events == [Count{.service_started, 2}]
	assert journal.summary_recent(max_tail_records, options)!.events == [Count{.service_started, 3}]
}

fn fill_for_rotation(active string) {
	// Force the rotation edge without thousands of test-only sync calls.
	fd := C.open(&char(active.str), C.O_RDWR | C.O_CLOEXEC, 0)
	assert fd >= 0
	assert C.ftruncate(fd, journal_limit - 2) == 0
	assert C.close(fd) == 0
}

fn test_rotation_keeps_only_current_and_previous_files() {
	home := private_home()!
	defer { os.rmdir_all(home) or {} }
	journal := session(home)!
	journal.append(event(.boot_started, 'initial', 0, 0))!
	dir := os.join_path(home, '.vinix-diagnostics')
	active := os.join_path(dir, active_file)
	previous := os.join_path(dir, previous_file)
	for index in 0 .. 2 {
		fill_for_rotation(active)
		journal.append(event(.desktop_timeout, 'desktop', 0, index))!
		assert os.file_size(active) < record_limit
		assert os.file_size(previous) == journal_limit - 2
	}
	mut contents := os.ls(dir)!
	contents.sort()
	assert contents == [active_file, previous_file, 'lock']
	retained := journal.summary()!.events
	assert retained == [Count{.desktop_timeout, 2}], '${retained}'
}

struct FollowEvents {
mut:
	components []string
}

fn test_follow_drains_rotation_in_order_and_detects_a_retention_gap() {
	home := private_home()!
	defer { os.rmdir_all(home) or {} }
	journal := session(home)!
	mut cursor := FollowCursor{}
	defer { cursor.file.close() }
	mut seen := &FollowEvents{}
	visit := fn [mut seen] (e Event) {
		seen.components << e.component.clone()
	}
	active := os.join_path(home, '.vinix-diagnostics', active_file)
	journal.append(event(.boot_started, 'preexisting', 0, 0))!
	mut file := os.open_append(active)!
	file.write_string(json_line(event(.boot_started, 'old-interrupted', 0, 0)))!
	file.close()
	journal.follow_sample(mut cursor, .skip_retained, visit, kind: .desktop_ready)!
	journal.append(event(.desktop_ready, 'new-before-rotate', 0, 0))!
	journal.append(event(.process_failed, 'unselected-event', 0, 0))!
	dir := journal.open_directory(false)!
	held := journal.lock(dir, true)!
	mut busy := false
	journal.follow_sample(mut cursor, .next, visit, kind: .desktop_ready) or {
		busy = err.code() == journal_busy_code
		unsafe { err.free() }
	}
	held.close()
	C.close(dir)
	assert busy && seen.components.len == 0
	fill_for_rotation(active)
	journal.append(event(.desktop_ready, 'new-after-rotate', 0, 0))!
	journal.follow_sample(mut cursor, .next, visit, kind: .desktop_ready)!
	journal.follow_sample(mut cursor, .next, visit, kind: .desktop_ready)!
	assert seen.components == ['new-before-rotate', 'new-after-rotate']

	for _ in 0 .. 2 {
		fill_for_rotation(active)
		journal.append(event(.desktop_ready, 'missed-rotation', 0, 0))!
	}
	journal.follow_sample(mut cursor, .next, visit, kind: .desktop_ready) or {
		assert err.msg() == 'diagnostics journal rotated past the follow cursor'
		return
	}
	assert false
}

fn test_follow_from_empty_ignores_torn_rows_and_other_boots() {
	home := private_home()!
	defer { os.rmdir_all(home) or {} }
	journal := session(home)!
	mut cursor := FollowCursor{}
	defer { cursor.file.close() }
	mut seen := &FollowEvents{}
	visit := fn [mut seen] (e Event) {
		seen.components << e.component.clone()
	}
	boot := '00112233-4455-4677-8899-aabbccddeeff'
	journal.follow_sample(mut cursor, .skip_retained, visit, boot_id: boot)!
	journal.follow_sample(mut cursor, .next, visit, boot_id: boot)!
	journal.append(event(.boot_started, 'overwritten-fixture', 0, 0))!
	active := os.join_path(home, '.vinix-diagnostics', active_file)
	event := event(.boot_started, 'first-record', 0, 0)
	prior := Event{ ...event, component: 'older-boot', boot_id: 'fedcba98-7654-4321-a234-56789abcdef0' }
	live := Event{ ...event, boot_id: boot }
	torn := Event{ ...live, component: 'interrupted' }
	legacy_kind := json_line(live).replace('"boot_started"', '0')
	os.write_file(active, '${json_line(prior)}\n${legacy_kind}\n${json_line(torn)}')!
	journal.follow_sample(mut cursor, .next, visit, boot_id: boot)!
	journal.follow_sample(mut cursor, .next, visit, boot_id: boot)!
	mut file := os.open_append(active)!
	file.write_string('!\n${json_line(Event{ ...live, component: 'next-record' })}\n')!
	file.close()
	journal.follow_sample(mut cursor, .next, visit, boot_id: boot)!
	assert seen.components == ['first-record', 'next-record']
}

fn test_follow_replays_both_files_then_reads_live_appends_once_across_rotation() ! {
	home := private_home()!
	defer { os.rmdir_all(home) or {} }
	journal := session(home)!
	active := os.join_path(home, '.vinix-diagnostics', active_file)
	retained := event(.service_started, 'previous', 0, 0)
	journal.append(retained)!
	fill_for_rotation(active)
	journal.append(Event{...retained, component: 'active'})!
	journal.append(Event{...retained, component: 'different-kind', kind: .service_exited})!
	mut file := os.open_append(active)!
	file.write_string(json_line(Event{...retained, component: 'torn-record'}))!
	file.close()
	mut cursor := FollowCursor{}
	defer { cursor.file.close() }
	mut seen := &FollowEvents{}
	visit := fn [mut seen, journal, retained] (e Event) {
		seen.components << e.component.clone()
		if e.component == 'previous' {
			journal.append(Event{...retained, component: 'during-replay'}) or { panic(err) }
		}
	}
	journal.follow_sample(mut cursor, .read_retained, visit, kind: .service_started)!
	assert seen.components == ['previous', 'active']
	fill_for_rotation(active)
	journal.append(Event{...retained, component: 'after-rotation'})!
	journal.follow_sample(mut cursor, .next, visit, kind: .service_started)!
	journal.follow_sample(mut cursor, .next, visit, kind: .service_started)!
	assert seen.components == ['previous', 'active', 'during-replay', 'after-rotation']
}

fn test_journal_refuses_symlink_hard_link_and_world_readable_file() {
	home := private_home()!
	defer { os.rmdir_all(home) or {} }
	out := os.join_path(home, 'unrelated')
	os.write_file(out, 'keep me')!
	os.chmod(out, 0o600)!
	journal := session(home)!
	private := os.join_path(home, '.vinix-diagnostics')
	os.symlink(home, private)!
	record := event(.boot_started, 'init', 0, 0)
	if _ := journal.append(record) {
		assert false
	}
	os.rm(private)!
	journal.append(record)!
	path := os.join_path(private, active_file)
	os.rm(path)!
	os.symlink(out, path)!
	if _ := journal.append(record) {
		assert false
	}
	if _ := journal.summary() {
		assert false
	}
	os.rm(path)!
	os.link(out, path)!
	if _ := journal.append(record) {
		assert false
	}
	assert os.read_file(out)! == 'keep me'
	os.rm(path)!
	journal.append(record)!
	os.chmod(path, 0o644)!
	if _ := journal.append(record) {
		assert false
	}
	if _ := journal.summary() {
		assert false
	}
}

fn test_repeated_supervisor_reports_release_allocations() {
	$if track_heap ? {
		home := private_home()!
		defer { os.rmdir_all(home) or {} }
		journal := session(home)!
		journal.append(event(.service_started, 'boot', 1, 0))!
		C.vinix_heap_begin()
		for _ in 0 .. 100 {
			journal.append(event(.service_exited, 'long-running-service', 2100, 256))!
		}
		assert C.vinix_heap_end() == 0
	}
}

fn test_repeated_follow_samples_release_record_buffers() {
	$if track_heap ? {
		home := private_home()!
		defer { os.rmdir_all(home) or {} }
		journal := session(home)!
		mut cursor := FollowCursor{}
		defer { cursor.file.close() }
		ignore_event := fn (_ Event) {}
		journal.append(event(.service_started, 'boot', 1, 0))!
		journal.follow_sample(mut cursor, .skip_retained, ignore_event, kind: .service_exited)!
		C.vinix_heap_begin()
		for _ in 0 .. 100 {
			journal.append(event(.service_exited, 'long-running-service', 2100, 256))!
			journal.follow_sample(mut cursor, .next, ignore_event, kind: .service_exited)!
		}
		// json2 uses a one-byte EOF marker in each of the two JSON parses.
		assert C.vinix_heap_end() <= 2 * 100
	}
}

fn test_repeated_tail_releases_selected_records() {
	$if track_heap ? {
		home := private_home()!
		defer { os.rmdir_all(home) or {} }
		journal := session(home)!
		for pid in 1 .. 4 {
			journal.append(event(.service_started, 'private-service', pid, 0))!
		}
		ignore_event := fn (_ Event) {}
		journal.tail(2, ignore_event)!
		C.vinix_heap_begin()
		for _ in 0 .. 100 {
			journal.tail(2, ignore_event)!
		}
		// The two JSON parses already retain one EOF byte each per record.
		retained := C.vinix_heap_end()
		assert retained <= 6 * 100, 'tail retained ${retained} bytes'
		C.vinix_heap_begin()
		for _ in 0 .. 100 {
			summary := journal.summary_recent(2)!
			assert summary.events.len == 1 && summary.events[0].count == 2
			unsafe { summary.events.free() }
		}
		exported := C.vinix_heap_end()
		assert exported <= retained, 'recent export retained ${exported} bytes, tail retained ${retained}'
	}
}

fn test_repeated_boot_inventory_releases_indexes_and_identifiers() {
	$if track_heap ? {
		home := private_home()!
		defer { os.rmdir_all(home) or {} }
		journal := session(home)!
		base := event(.service_started, 'private-service', 1122, 0)
		journal.append(base)!
		active := '${home}/.vinix-diagnostics/${active_file}'
		mut file := os.create(active)!
		for index in 0 .. 24 {
			id := '${index:08x}-2345-4567-8910-a1b2c3d4e5f6'
			line := json_line(Event{...base, boot_id: id})
			file.write_string('${line}\n${line}\n')!
		}
		file.close()
		ignore_event := fn (_ Event) {}
		C.vinix_heap_begin()
		for _ in 0 .. 100 {
			journal.scan(ignore_event)!
		}
		parser_bytes := C.vinix_heap_end()
		C.vinix_heap_begin()
		for _ in 0 .. 100 {
			inventory := journal.boot_inventory()!
			assert inventory.boots.len == 24 && inventory.boots[23].records == 2
			inventory.release()
		}
		// The same tagged rows are decoded by the baseline scan.
		retained := C.vinix_heap_end()
		assert retained <= parser_bytes, 'boot inventory retained ${retained} bytes, scan retained ${parser_bytes}'
	}
}

fn test_repeated_boot_comparisons_release_counts_and_identifiers() {
	$if track_heap ? {
		home := private_home()!
		defer { os.rmdir_all(home) or {} }
		journal := session(home)!
		base := event(.service_started, 'private-service', 1122, 0)
		before := 'fedcba98-7654-4321-a234-56789abcdef0'
		after := '00112233-4455-4677-8899-aabbccddeeff'
		journal.append(base)!
		previous := '${home}/.vinix-diagnostics/${previous_file}'
		active := '${home}/.vinix-diagnostics/${active_file}'
		old_line := json_line(Event{...base, boot_id: before})
		new_line := json_line(Event{...base, boot_id: after})
		os.write_file(previous, '${old_line}\n')!
		os.chmod(previous, 0o600)!
		os.write_file(active, '${old_line}\n${new_line}\n')!
		ignore_event := fn (_ Event) {}
		C.vinix_heap_begin()
		for _ in 0 .. 100 {
			journal.scan(ignore_event)!
		}
		parser_bytes := C.vinix_heap_end()
		C.vinix_heap_begin()
		for _ in 0 .. 100 {
			comparison := journal.compare_boots(before, after, uptime_from_ms: 0, uptime_to_ms: max_i64)!
			assert comparison.events.len == 1 && comparison.events[0].delta == -1
			unsafe { comparison.events.free() }
		}
		retained := C.vinix_heap_end()
		assert retained <= parser_bytes, 'boot comparison retained ${retained} bytes, scan retained ${parser_bytes}'
		C.vinix_heap_begin()
		for _ in 0 .. 100 {
			journal.scan(ignore_event)!
			// The backwards selector decodes the current row and the previous row.
			journal.tail(2, ignore_event)!
		}
		auto_parser_bytes := C.vinix_heap_end()
		C.vinix_heap_begin()
		for _ in 0 .. 100 {
			comparison := journal.compare_current_previous_boots(after, uptime_from_ms: 0,
				uptime_to_ms: max_i64)!
			assert comparison.events.len == 1
			assert comparison.events[0] == BootEventComparison{.service_started, 2, 1, -1}
			unsafe { comparison.events.free() }
		}
		auto_retained := C.vinix_heap_end()
		assert auto_retained <= auto_parser_bytes, 'automatic comparison retained ${auto_retained} bytes, parser baseline ${auto_parser_bytes}'
		C.vinix_heap_begin()
		for _ in 0 .. 100 {
			comparison := journal.compare_current_previous_timelines(TimelineWindow{0, 1000,
				max_timeline_buckets}, after)!
			assert comparison.buckets.len == max_timeline_buckets
			comparison.release()
		}
		timeline_retained := C.vinix_heap_end()
		assert timeline_retained <= auto_parser_bytes, 'timeline comparison retained ${timeline_retained} bytes, parser baseline ${auto_parser_bytes}'
	}
}

fn test_repeated_previous_boot_reads_release_selected_identifiers() {
	$if track_heap ? {
		home := private_home()!
		defer { os.rmdir_all(home) or {} }
		journal := session(home)!
		base := event(.service_started, 'private-service', 1122, 0)
		current := '00112233-4455-4677-8899-aabbccddeeff'
		prior := 'fedcba98-7654-4321-a234-56789abcdef0'
		journal.append(base)!
		active := '${home}/.vinix-diagnostics/${active_file}'
		first := json_line(Event{...base, boot_id: prior})
		second := json_line(Event{...base, boot_id: current})
		os.write_file(active, '${first}\n${second}\n')!
		ignore_event := fn (_ Event) {}
		C.vinix_heap_begin()
		for _ in 0 .. 100 {
			// Match the unfiltered decode of both rows for each selection,
			// followed by the explicitly filtered scan and tail.
			journal.scan(ignore_event)!
			journal.scan(ignore_event, boot_id: prior)!
			journal.tail(2, ignore_event)!
			journal.tail(1, ignore_event, boot_id: prior)!
		}
		parser_bytes := C.vinix_heap_end()
		C.vinix_heap_begin()
		for _ in 0 .. 100 {
			journal.scan(ignore_event, previous_to_boot_id: current)!
			journal.tail(1, ignore_event, previous_to_boot_id: current)!
		}
		retained := C.vinix_heap_end()
		assert retained <= parser_bytes, 'previous boot retained ${retained} bytes, parser baseline ${parser_bytes}'
	}
}
