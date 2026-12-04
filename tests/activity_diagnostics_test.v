// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.activityproc
import os

fn test_activity_history_is_bounded_and_retains_valid_zeroes() {
	mut history := ActivityDiagnostics{}
	mut row := ActivityRow{ pid: 42, memory_bytes: 4096 }
	io := activity_inspector_io_snapshot('net_recv_bytes: 0\n', true)
	for index in 1 .. activity_diagnostic_samples + 5 {
		row.cpu_time_ns = u64(index * 100)
		history.apply(&row, u64(index), io, true, u64(index), u64(0), none)
	}
	assert history.count == activity_diagnostic_samples
	assert history.first_ns == 1
	point := history.sample_at(0)
	assert point.at_ns == activity_diagnostic_samples + 4
	assert point.cpu_ns == row.cpu_time_ns
	assert point.gpu_ns == activity_gpu_unavailable
	assert point.rss_bytes == 4096
	assert (point.received_bytes or { u64(9) }) == 0
	assert point.sent_bytes == none
	assert (point.wakeups or { u64(0) }) == point.at_ns
	assert (point.idle_dispatches or { u64(9) }) == 0
	assert history.sample_at(history.count - 1).at_ns == 5
	history.apply(&row, point.at_ns, ActivityInspectorIoSnapshot{}, false, none, none, none)
	assert history.sample_at(0).received_bytes != none
	history.apply(&row, 1, ActivityInspectorIoSnapshot{}, false, none, none, none)
	assert history.count == activity_diagnostic_samples
	assert history.sample_at(0).at_ns == point.at_ns
	assert history.sample_at(0).wakeups == point.wakeups
	assert history.sample_at(0).idle_dispatches == point.idle_dispatches
}

fn test_activity_history_displays_rates_for_adjacent_verified_counters() {
	mut inspector := ActivityInspector{width: 1000}
	defer { inspector.close() }
	row := ActivityRow{pid: 42, accounting_id: 300}
	io := ActivityInspectorIoSnapshot{}

	inspector.diagnostics.apply(&row, 1_000_000_000, io, true, u64(4), u64(9), none)
	inspector.rebuild_diagnostics()
	assert !inspector.diagnostic_lines.any(it.contains('/s'))
	inspector.diagnostics.apply(&row, 3_000_000_000, io, true, u64(7), u64(9), none)
	inspector.diagnostics.apply(&row, 4_000_000_000, io, true, none, u64(11), none)
	// Neither a missing counter nor a counter reset supplies a baseline.
	inspector.diagnostics.apply(&row, 6_000_000_000, io, true, u64(8), u64(9), none)
	inspector.diagnostics.apply(&row, 7_000_000_000, io, true, u64(9), u64(10), none)
	inspector.rebuild_diagnostics()
	expected := ['Event wakeups 1.0/s · Dispatches from idle 1.0/s',
		'Event wakeups Unknown · Dispatches from idle 2.0/s',
		'Event wakeups 1.5/s · Dispatches from idle 0/s']!
	mut index := 0
	for line in inspector.diagnostic_lines {
		if !line.contains('/s') { continue }
		assert index < expected.len
		assert line == expected[index]
		index++
	}
	assert index == expected.len
}

fn test_activity_history_rates_use_monotonic_nanoseconds() {
	assert activity_diagnostic_rate(u64(5), u64(4), 500_000_000) == ?f64(2)
	assert activity_diagnostic_rate(u64(5), u64(4), 500_000) == ?f64(2000)
	assert activity_diagnostic_rate(u64(1), u64(2), 1) == none
	assert activity_diagnostic_rate(u64(2), u64(1), 0) == none
	assert activity_diagnostic_rate(none, u64(1), 1) == none
}

fn test_activity_history_shows_verified_disk_rates_independently() {
	mut inspector := ActivityInspector{width: 1000}
	defer { inspector.close() }
	row := ActivityRow{pid: 42, accounting_id: 300}
	initial := activity_inspector_io_snapshot('read_bytes: 0\nwrite_bytes: 7\nrchar: 10240\n', true)
	busy := activity_inspector_io_snapshot('read_bytes: 2048\nwrite_bytes: 7\nrchar: 10240\n', true)
	reset := activity_inspector_io_snapshot('read_bytes: 16\nwrite_bytes: 23\n', true)
	missing := activity_inspector_io_snapshot('read_bytes: 24\nwchar: 16384\n', true)
	recovered := activity_inspector_io_snapshot('read_bytes: 32\nwrite_bytes: 24\n', true)
	inspector.diagnostics.apply(&row, 1_000_000_000, initial, true, none, none, none)
	inspector.rebuild_diagnostics()
	assert !inspector.diagnostic_lines.any(it.contains('Disk read'))
	inspector.diagnostics.apply(&row, 3_000_000_000, busy, true, none, none, none)
	inspector.diagnostics.apply(&row, 5_000_000_000, reset, true, none, none, none)
	inspector.diagnostics.apply(&row, 6_000_000_000, missing, true, none, none, none)
	inspector.diagnostics.apply(&row, 7_000_000_000, recovered, false, none, none, none)
	point := inspector.diagnostics.sample_at(0)
	assert point.disk_read_bytes == none && point.disk_write_bytes == none
	inspector.diagnostics.apply(&row, 8_000_000_000, recovered, true, none, none, none)
	inspector.rebuild_diagnostics()
	expected := ['Disk read 8 B/s · Disk write Unknown',
		'Disk read Unknown · Disk write 8 B/s',
		'Disk read 1.0 KB/s · Disk write 0 B/s']!
	mut index := 0
	for line in inspector.diagnostic_lines {
		if !line.contains('Disk read') { continue }
		assert index < expected.len
		assert line == expected[index]
		index++
	}
	assert index == expected.len
	slow := activity_diagnostic_byte_rate_text(f64(0.25))
	defer { unsafe { slow.free() } }
	assert slow == '<1 B/s'
}

fn test_activity_history_shows_network_rates_only_between_verified_samples() {
	mut inspector := ActivityInspector{width: 1000}
	defer { inspector.close() }
	row := ActivityRow{pid: 42, accounting_id: 300}
	initial := activity_inspector_io_snapshot('net_recv_bytes: 0\nnet_send_bytes: 100\n', true)
	busy := activity_inspector_io_snapshot('net_recv_bytes: 2048\nnet_send_bytes: 100\n', true)
	reset := activity_inspector_io_snapshot('net_recv_bytes: 16\nnet_send_bytes: 140\n', true)
	missing := activity_inspector_io_snapshot('net_recv_bytes: 24\n', true)
	unverified := activity_inspector_io_snapshot('net_recv_bytes: 32\nnet_send_bytes: 160\n', true)
	recovered := activity_inspector_io_snapshot('net_recv_bytes: 40\nnet_send_bytes: 200\n', true)
	slow := activity_inspector_io_snapshot('net_recv_bytes: 41\nnet_send_bytes: 200\n', true)
	inspector.diagnostics.apply(&row, 1_000_000_000, initial, true, none, none, none)
	inspector.rebuild_diagnostics()
	assert !inspector.diagnostic_lines.any(it.contains('Network received'))
	inspector.diagnostics.apply(&row, 3_000_000_000, busy, true, none, none, none)
	inspector.diagnostics.apply(&row, 4_000_000_000, reset, true, none, none, none)
	inspector.diagnostics.apply(&row, 5_000_000_000, missing, true, none, none, none)
	inspector.diagnostics.apply(&row, 6_000_000_000, unverified, false, none, none, none)
	inspector.diagnostics.apply(&row, 7_000_000_000, recovered, true, none, none, none)
	inspector.diagnostics.apply(&row, 67_000_000_000, slow, true, none, none, none)
	inspector.rebuild_diagnostics()
	assert inspector.diagnostic_lines.any(it.contains('Received 32 B · Sent 160 B'))
	expected := ['Network received <1 B/s · Network sent 0 B/s',
		'Network received 8 B/s · Network sent Unknown',
		'Network received Unknown · Network sent 40 B/s',
		'Network received 1.0 KB/s · Network sent 0 B/s']!
	mut index := 0
	for line in inspector.diagnostic_lines {
		if !line.contains('Network received') { continue }
		assert index < expected.len
		assert line == expected[index]
		index++
	}
	assert index == expected.len
}

fn test_activity_history_shows_page_fault_rates_only_between_live_verified_samples() {
	mut inspector := ActivityInspector{width: 1000}
	defer { inspector.close() }
	mut row := ActivityRow{pid: 42, accounting_id: 300, state: `S`}
	io := ActivityInspectorIoSnapshot{}
	initial := activityproc.ProcessAccounting{page_faults: activityproc.ProcessPageFaults{major: 1}}
	busy := activityproc.ProcessAccounting{page_faults: activityproc.ProcessPageFaults{minor: 3, major: 1}}
	reset := activityproc.ProcessAccounting{page_faults: activityproc.ProcessPageFaults{minor: 1, major: 3}}
	recovered := activityproc.ProcessAccounting{page_faults: activityproc.ProcessPageFaults{minor: 9, major: 4}}
	slow := activityproc.ProcessAccounting{page_faults: activityproc.ProcessPageFaults{minor: 10, major: 4}}
	inspector.diagnostics.apply(&row, 1_000_000_000, io, true, none, none, initial)
	inspector.rebuild_diagnostics()
	assert !inspector.diagnostic_lines.any(it.contains('Minor page faults'))
	inspector.diagnostics.apply(&row, 3_000_000_000, io, true, none, none, busy)
	inspector.diagnostics.apply(&row, 4_000_000_000, io, true, none, none, reset)
	inspector.diagnostics.apply(&row, 5_000_000_000, io, true, none, none, none)
	inspector.diagnostics.apply(&row, 6_000_000_000, io, false, none, none, recovered)
	assert inspector.diagnostics.sample_at(0).accounting == none
	inspector.diagnostics.apply(&row, 7_000_000_000, io, true, none, none, recovered)
	inspector.diagnostics.apply(&row, 67_000_000_000, io, true, none, none, slow)
	row.state = `Z`
	inspector.diagnostics.apply(&row, 68_000_000_000, io, true, none, none, slow)
	assert inspector.diagnostics.sample_at(0).accounting == none
	inspector.rebuild_diagnostics()
	expected := ['Minor page faults <0.1/s · Major page faults 0/s',
		'Minor page faults Unknown · Major page faults 2.0/s',
		'Minor page faults 1.5/s · Major page faults 0/s']!
	mut index := 0
	for line in inspector.diagnostic_lines {
		if !line.contains('Minor page faults') { continue }
		assert index < expected.len
		assert line == expected[index]
		index++
	}
	assert index == expected.len
}

fn test_activity_process_stat_reads_cpu_counter_pair_in_clock_ticks() {
	prefix := '42 (name with ) delimiter\n) S 1 5 7 0 -1 0 8 666 3 777'
	expected := activityproc.ProcessPageFaults{minor: 8, major: 3}
	regular := activityproc.parse_process_accounting('${prefix} 23 7 555 444 20 0 1\n', 42) or {
		panic('missing complete process stat')
	}
	assert regular.page_faults == expected
	assert regular.cpu_times == ?activityproc.ProcessCpuTimes(activityproc.ProcessCpuTimes{
		user_ns: 230_000_000
		system_ns: 70_000_000
	})
	zero := activityproc.parse_process_accounting('${prefix} 0 0 555 444\n', 42) or {
		panic('missing zero CPU times')
	}
	assert zero.cpu_times == ?activityproc.ProcessCpuTimes(activityproc.ProcessCpuTimes{})
	for suffix in ['', ' 123', ' -1 0', ' 0 -1', ' 0 18446744073709551615']! {
		reading := activityproc.parse_process_accounting('${prefix}${suffix}\n', 42) or {
			panic('unavailable CPU times lost the existing fault counters')
		}
		assert reading.page_faults == expected && reading.cpu_times == none
	}
	assert activityproc.parse_process_accounting('${prefix} 5 7\n', 43) == none
	assert activityproc.parse_process_accounting('${prefix} 5 bad\n', 42) == none
	assert activityproc.parse_process_accounting('${prefix} 5 7', 42) == none
}

fn test_activity_history_shows_cpu_split_only_for_verified_live_samples() {
	mut inspector := ActivityInspector{width: 1000}
	defer { inspector.close() }
	mut row := ActivityRow{pid: 42, accounting_id: 300, state: `S`}
	io := ActivityInspectorIoSnapshot{}
	zero := activityproc.ProcessAccounting{cpu_times: activityproc.ProcessCpuTimes{}}
	busy := activityproc.ProcessAccounting{cpu_times: activityproc.ProcessCpuTimes{
		user_ns: 2_980_000_000
		system_ns: 40_000_000
	}}
	inspector.diagnostics.apply(&row, 1, io, true, none, none, zero)
	inspector.diagnostics.apply(&row, 2, io, true, none, none, busy)
	inspector.diagnostics.apply(&row, 3, io, true, none, none, activityproc.ProcessAccounting{})
	inspector.diagnostics.apply(&row, 4, io, false, none, none, busy)
	row.state = `Z`
	inspector.diagnostics.apply(&row, 5, io, true, none, none, busy)
	inspector.rebuild_diagnostics()
	assert inspector.diagnostic_lines.filter(it.starts_with('User CPU ') && it.ends_with(' s')) ==
		['User CPU 2.98 s · System CPU 0.04 s', 'User CPU 0.00 s · System CPU 0.00 s']
}

fn test_activity_history_shows_user_and_system_cpu_utilization_for_adjacent_live_samples() {
	mut inspector := ActivityInspector{width: 1000}
	defer { inspector.close() }
	mut row := ActivityRow{pid: 42, accounting_id: 300, state: `S`, cpu_time_ns: 8_000_000_000}
	io := ActivityInspectorIoSnapshot{}
	zero := activityproc.ProcessAccounting{cpu_times: activityproc.ProcessCpuTimes{}}
	busy := activityproc.ProcessAccounting{cpu_times: activityproc.ProcessCpuTimes{
		user_ns: 3_020_000_000
	}}
	user_reset := activityproc.ProcessAccounting{cpu_times: activityproc.ProcessCpuTimes{
		user_ns: 1_000_000_000
		system_ns: 30_000_000
	}}
	system_reset := activityproc.ProcessAccounting{cpu_times: activityproc.ProcessCpuTimes{
		user_ns: 2_000_000_000
	}}
	inspector.diagnostics.apply(&row, 1_000_000_000, io, true, none, none, zero)
	inspector.rebuild_diagnostics()
	assert !inspector.diagnostic_lines.any(it.starts_with('User CPU usage'))
	inspector.diagnostics.apply(&row, 3_000_000_000, io, true, none, none, busy)
	inspector.diagnostics.apply(&row, 3_000_000_000, io, true, none, none, busy)
	inspector.diagnostics.apply(&row, 3_500_000_000, io, true, none, none, user_reset)
	inspector.diagnostics.apply(&row, 4_500_000_000, io, true, none, none, system_reset)
	inspector.diagnostics.apply(&row, 5_000_000_000, io, true, none, none, activityproc.ProcessAccounting{})
	inspector.diagnostics.apply(&row, 6_000_000_000, io, true, none, none, busy)
	inspector.diagnostics.apply(&row, 7_000_000_000, io, false, none, none, busy)
	inspector.diagnostics.apply(&row, 8_000_000_000, io, true, none, none, busy)
	row.state = `Z`
	inspector.diagnostics.apply(&row, 9_000_000_000, io, true, none, none, busy)
	inspector.rebuild_diagnostics()
	assert inspector.diagnostic_lines.filter(it.starts_with('User CPU usage')) ==
		['User CPU usage 100% · System CPU usage Unknown',
		'User CPU usage Unknown · System CPU usage 6.0%',
		'User CPU usage 151% · System CPU usage 0%']
	assert inspector.diagnostic_lines.any(it.starts_with('CPU time 8.00'))
	inspector.diagnostics.apply(&row, 1, io, true, none, none, busy)
	inspector.rebuild_diagnostics()
	assert inspector.diagnostic_lines.filter(it.starts_with('User CPU usage')).len == 3
}

fn test_activity_history_cpu_utilization_translations_use_drawable_glyphs() {
	prior := desktop_language
	defer { set_desktop_language(prior) }
	fonts := load_fonts()
	for language in desktop_languages {
		set_desktop_language(language)
		percent := activity_diagnostic_cpu_percent_text(1.5)
		unknown := tr('activity.inspector.io.unknown')
		line := tr_fill2('activity.inspector.history_cpu_rates', percent, unknown)
		defer { unsafe { percent.free() line.free() } }
		assert percent.contains('%') && line.contains(percent) && line.contains(unknown)
		assert line != tr('activity.inspector.history_cpu_rates')
		for character in line.runes() {
			if character == ` ` { continue }
			for face in fonts {
				glyph := face.glyph_for(u32(character))
				assert glyph.width > 0 && glyph.height > 0, '${language.code()} CPU utilization: no glyph for ${character}'
			}
		}
	}
}

fn test_activity_history_shows_gpu_engine_usage_for_verified_live_samples() {
	mut inspector := ActivityInspector{width: 1000}
	defer { inspector.close() }
	mut row := ActivityRow{pid: 42, accounting_id: 300, state: `S`, gpu_time_ns: 0}
	io := ActivityInspectorIoSnapshot{}
	inspector.diagnostics.apply(&row, 1_000_000_000, io, true, none, none, none)
	assert inspector.diagnostics.sample_at(0).gpu_percent == none
	inspector.diagnostics.apply(&row, 2_000_000_000, io, true, none, none, none)
	assert inspector.diagnostics.sample_at(0).gpu_percent == ?f64(0)
	row.gpu_time_ns = 3_000_000_000
	inspector.diagnostics.apply(&row, 4_000_000_000, io, true, none, none, none)
	assert inspector.diagnostics.sample_at(0).gpu_percent == ?f64(150)
	inspector.diagnostics.apply(&row, 4_000_000_000, io, true, none, none, none)
	assert inspector.diagnostics.count == 3
	assert inspector.diagnostics.sample_at(0).gpu_percent == ?f64(150)

	row.gpu_time_ns = 60_000_000
	inspector.diagnostics.apply(&row, 5_000_000_000, io, true, none, none, none)
	assert inspector.diagnostics.sample_at(0).gpu_percent == none
	row.gpu_time_ns += 125_000_000
	inspector.diagnostics.apply(&row, 6_000_000_000, io, true, none, none, none)
	assert inspector.diagnostics.sample_at(0).gpu_percent == ?f64(12.5)

	row.gpu_time_ns = activity_gpu_unavailable
	inspector.diagnostics.apply(&row, 7_000_000_000, io, true, none, none, none)
	assert inspector.diagnostics.sample_at(0).gpu_percent == none
	row.gpu_time_ns = 0
	inspector.diagnostics.apply(&row, 8_000_000_000, io, true, none, none, none)
	assert inspector.diagnostics.sample_at(0).gpu_percent == none
	inspector.diagnostics.apply(&row, 9_000_000_000, io, false, none, none, none)
	assert inspector.diagnostics.sample_at(0).gpu_percent == none
	inspector.diagnostics.apply(&row, 10_000_000_000, io, true, none, none, none)
	assert inspector.diagnostics.sample_at(0).gpu_percent == none
	row.accounting_id = 301
	inspector.diagnostics.apply(&row, 11_000_000_000, io, true, none, none, none)
	assert inspector.diagnostics.sample_at(0).gpu_percent == none
	row.state = `Z`
	inspector.diagnostics.apply(&row, 12_000_000_000, io, true, none, none, none)
	assert inspector.diagnostics.sample_at(0).gpu_percent == none

	inspector.rebuild_diagnostics()
	assert inspector.diagnostic_lines.filter(it.starts_with('GPU engine usage')) ==
		['GPU engine usage 12.5% (100% = one engine)', 'GPU engine usage 150% (100% = one engine)',
		'GPU engine usage 0% (100% = one engine)']
	assert inspector.diagnostic_lines.any(it.contains('GPU time Unknown'))
}

fn test_activity_history_gpu_gaps_survive_without_reusing_a_baseline() {
	mut app := ActivityApp{}
	defer { app.close_app() }
	app.inspector.pid = 42
	app.inspector.accounting_id = 300
	mut row := ActivityRow{pid: 42, accounting_id: 300, gpu_time_ns: 0}
	io := ActivityInspectorIoSnapshot{}
	app.inspector.diagnostics.apply(&row, 1_000_000_000, io, true, none, none, none)
	app.monitor.process_total = 1
	app.refresh_inspector()
	assert !app.inspector.exited
	row.gpu_time_ns = 250_000_000
	app.inspector.diagnostics.apply(&row, 2_000_000_000, io, true, none, none, none)
	assert app.inspector.diagnostics.sample_at(0).gpu_percent == none
	app.inspector.diagnostics.apply(&row, 3_000_000_000, io, true, none, none, none)
	assert app.inspector.diagnostics.sample_at(0).gpu_percent == ?f64(0)
	row.gpu_time_ns += 1
	app.inspector.diagnostics.apply(&row, 3_000_000_000, io, true, none, none, none)
	app.inspector.diagnostics.apply(&row, 4_000_000_000, io, true, none, none, none)
	assert app.inspector.diagnostics.sample_at(0).gpu_percent == none
	app.inspector.diagnostics.apply(&row, 0, io, true, none, none, none)
	app.inspector.diagnostics.apply(&row, 5_000_000_000, io, true, none, none, none)
	assert app.inspector.diagnostics.sample_at(0).gpu_percent == none
	app.inspector.diagnostics.apply(&row, 1, io, true, none, none, none)
	assert app.inspector.diagnostics.count == 5
	assert app.inspector.diagnostics.sample_at(2).gpu_percent == ?f64(0)
	assert app.inspector.diagnostics.sample_at(0).gpu_percent == none
	row.accounting_id = 0
	app.inspector.diagnostics.apply(&row, 6_000_000_000, io, true, none, none, none)
	app.inspector.diagnostics.apply(&row, 7_000_000_000, io, true, none, none, none)
	assert app.inspector.diagnostics.sample_at(0).gpu_percent == none
}

fn test_activity_history_rates_keep_completed_intervals_across_observation_gaps() {
	mut app := ActivityApp{}
	defer { app.close_app() }
	app.inspector.pid = 42
	app.inspector.accounting_id = 300
	app.inspector.width = 1000
	mut row := ActivityRow{pid: 42, accounting_id: 300, state: `S`, gpu_time_ns: 0}
	prior := activity_inspector_io_snapshot('read_bytes: 0\nwrite_bytes: 0\nnet_recv_bytes: 0\nnet_send_bytes: 0\n', true)
	busy := activity_inspector_io_snapshot('read_bytes: 64\nwrite_bytes: 0\nnet_recv_bytes: 0\nnet_send_bytes: 16\n', true)
	counted := activityproc.ProcessAccounting{
		page_faults: activityproc.ProcessPageFaults{minor: 2}
		cpu_times: activityproc.ProcessCpuTimes{user_ns: 500_000_000}
	}
	app.inspector.diagnostics.apply(&row, 1_000_000_000, prior, true, u64(0), u64(0),
		activityproc.ProcessAccounting{cpu_times: activityproc.ProcessCpuTimes{}})
	row.gpu_time_ns = 250_000_000
	app.inspector.diagnostics.apply(&row, 2_000_000_000, busy, true, u64(3), u64(0), counted)
	assert app.inspector.diagnostics.sample_at(0).rate_from_previous
	// A failed monitor read leaves both retained points in the ring.
	app.monitor.set_error('test snapshot failure'.clone())
	app.refresh_inspector()
	app.monitor.set_error('')
	app.inspector.diagnostics.apply(&row, 3_000_000_000, busy, true, u64(3), u64(0), counted)
	assert !app.inspector.diagnostics.sample_at(0).rate_from_previous
	app.inspector.diagnostics.apply(&row, 4_000_000_000, busy, true, u64(3), u64(0), counted)
	assert app.inspector.diagnostics.sample_at(0).rate_from_previous
	assert app.handle_browse(activity_action_pause)
	assert app.handle_browse(activity_action_pause)
	// A replay of the last point cannot rearm the baseline after a pause.
	app.inspector.diagnostics.apply(&row, 4_000_000_000, busy, true, u64(3), u64(0), counted)
	app.inspector.diagnostics.apply(&row, 5_000_000_000, busy, true, u64(3), u64(0), counted)
	assert !app.inspector.diagnostics.sample_at(0).rate_from_previous
	// A conflicting reading at the same timestamp keeps the old point intact.
	app.inspector.diagnostics.apply(&row, 5_000_000_000, prior, true, u64(0), u64(0), counted)
	app.inspector.diagnostics.apply(&row, 6_000_000_000, busy, true, u64(3), u64(0), counted)
	assert !app.inspector.diagnostics.sample_at(0).rate_from_previous
	app.inspector.diagnostics.apply(&row, 7_000_000_000, busy, false, u64(3), u64(0), counted)
	assert !app.inspector.diagnostics.sample_at(0).rate_from_previous
	app.inspector.diagnostics.apply(&row, 8_000_000_000, busy, true, u64(3), u64(0), counted)
	assert !app.inspector.diagnostics.sample_at(0).rate_from_previous
	row.accounting_id = 301
	app.inspector.diagnostics.apply(&row, 9_000_000_000, busy, true, u64(3), u64(0), counted)
	assert !app.inspector.diagnostics.sample_at(0).rate_from_previous
	app.inspector.diagnostics.apply(&row, 10_000_000_000, busy, true, u64(3), u64(0), counted)
	assert app.inspector.diagnostics.sample_at(0).rate_from_previous
	app.inspector.rebuild_diagnostics()
	for label in ['GPU engine usage', 'User CPU usage', 'Disk read', 'Network received',
		'Minor page faults', 'Event wakeups']! {
		assert app.inspector.diagnostic_lines.filter(it.starts_with(label)).len == 3
	}
	assert app.inspector.diagnostic_lines.contains('Event wakeups 3.0/s · Dispatches from idle 0/s')
	assert app.inspector.diagnostic_lines.contains('GPU engine usage 25.0% (100% = one engine)')
}

fn test_activity_inspector_report_keeps_verified_rates_and_gaps_after_exit() ! {
	mut inspector := ActivityInspector{pid: 42, pid_text: '42'.clone(), width: 170}
	defer { inspector.close() }
	mut row := ActivityRow{pid: 42, accounting_id: 300, state: `S`, gpu_time_ns: 0}
	initial := activity_inspector_io_snapshot('read_bytes: 0\nwrite_bytes: 0\nnet_recv_bytes: 0\nnet_send_bytes: 0\n', true)
	busy := activity_inspector_io_snapshot('read_bytes: 64\nwrite_bytes: 0\nnet_recv_bytes: 0\nnet_send_bytes: 16\n', true)
	missed := activity_inspector_io_snapshot('read_bytes: 256\nwrite_bytes: 0\nnet_recv_bytes: 0\nnet_send_bytes: 80\n', true)
	recovered := activity_inspector_io_snapshot('read_bytes: 1\nnet_recv_bytes: 2\n', true)
	inspector.diagnostics.apply(&row, 1_000_000_000, initial, true, u64(0), u64(0),
		activityproc.ProcessAccounting{cpu_times: activityproc.ProcessCpuTimes{}})
	row.gpu_time_ns = 250_000_000
	row.memory_bytes = 8192
	inspector.diagnostics.apply(&row, 2_000_000_000, busy, true, u64(3), u64(0),
		activityproc.ProcessAccounting{page_faults: activityproc.ProcessPageFaults{minor: 2},
			cpu_times: activityproc.ProcessCpuTimes{user_ns: 500_000_000}})
	inspector.diagnostics.break_rate_interval()
	inspector.diagnostics.apply(&row, 3_000_000_000, missed, true, u64(9), u64(0), none)
	row.memory_bytes = 4096
	inspector.diagnostics.apply(&row, 4_000_000_000, recovered, true, none, none, none)
	inspector.mark_exited()
	home := os.join_path(os.getenv_opt('TMPDIR') or { os.temp_dir() },
		'vinix-activity-history-report-${os.getpid()}')
	os.mkdir(home, mode: 0o700)!
	path := os.join_path(home, 'Activity-Monitor-42.txt')
	defer {
		os.rm(path) or {}
		os.rmdir(home) or {}
		unsafe { home.free() path.free() }
	}
	assert inspector.export_report(home)
	assert os.lstat(path)!.mode & 0o777 == 0o600
	report := os.read_file(path)!
	defer { unsafe { report.free() } }
	assert report.contains('PROCESS I/O (bytes)')
	assert report.ends_with('\nLatest activity samples\n'
		+ '3.00 since monitoring began\nResident memory change -4096 B\nGPU engine usage 0% (100% = one engine)\n'
		+ 'Network received 2 B/s · Network sent Unknown\n'
		+ '2.00 since monitoring began\n1.00 since monitoring began\n'
		+ 'Resident memory change +8192 B\n'
		+ 'GPU engine usage 25.0% (100% = one engine)\n'
		+ 'Disk read 64 B/s · Disk write 0 B/s\nNetwork received 0 B/s · Network sent 16 B/s\n'
		+ 'User CPU usage 50.0% · System CPU usage 0%\n'
		+ 'Minor page faults 2.0/s · Major page faults 0/s\n'
		+ 'Event wakeups 3.0/s · Dispatches from idle 0/s\n0.00 since monitoring began\n')
}

fn test_activity_history_only_export_omits_process_details_and_times_after_exit() ! {
	mut inspector := ActivityInspector{
		pid: 987654
		pid_text: '987654'.clone()
		command: 'private-command'.clone()
		executable: '/private/bin/private-command'.clone()
		files: '/private/open-file'.clone()
		io_raw: 'read_bytes: 1234'.clone()
	}
	defer { inspector.close() }
	home := os.join_path(os.getenv_opt('TMPDIR') or { os.temp_dir() },
		'vinix-activity-history-share-${os.getpid()}')
	os.mkdir(home, mode: 0o700)!
	path := os.join_path(home, 'Activity-Monitor-History-Rates.txt')
	detail_path := os.join_path(home, 'Activity-Monitor-987654.txt')
	previous_home := desktop_user_home
	desktop_user_home = home
	defer {
		desktop_user_home = previous_home
		os.rm(path) or {}
		os.rm(detail_path) or {}
		os.rmdir(home) or {}
		unsafe { home.free() path.free() detail_path.free() }
	}
	assert !inspector.export_history_rates(home)
	assert !os.exists(path)
	initial := activity_inspector_io_snapshot('read_bytes: 0\nwrite_bytes: 0\n', true)
	busy := activity_inspector_io_snapshot('read_bytes: 64\nwrite_bytes: 0\n', true)
	missed := activity_inspector_io_snapshot('read_bytes: 256\nwrite_bytes: 0\n', true)
	mut row := ActivityRow{pid: 987654, accounting_id: 300, state: `S`, gpu_time_ns: 0}
	started := u64(1_716_555_123_000_000_000)
	inspector.diagnostics.apply(&row, started, initial, true, u64(0), u64(0), none)
	row.gpu_time_ns = 250_000_000
	row.memory_bytes = 4096
	inspector.diagnostics.apply(&row, started + 1_000_000_000, busy, true, u64(3), u64(0), none)
	inspector.diagnostics.break_rate_interval()
	inspector.diagnostics.apply(&row, started + 2_000_000_000, missed, true, u64(9), u64(0), none)
	inspector.mark_exited()
	assert inspector.handle(activity_inspect_export_rates)
	assert !os.exists(path)
	assert inspector.handle(activity_inspect_diagnostics)
	assert inspector.handle(activity_inspect_export_rates)
	assert os.lstat(path)!.mode & 0o777 == 0o600
	assert !os.exists(detail_path)
	os.write_file(path, 'previous rates export\n')!
	os.chmod(path, 0o644)!
	assert inspector.handle(activity_inspect_export_rates)
	assert os.lstat(path)!.mode & 0o777 == 0o600
	assert inspector.handle(activity_inspect_export)
	full := os.read_file(detail_path)!
	rates := os.read_file(path)!
	defer { unsafe { full.free() rates.free() } }
	assert full.contains('PID: 987654\nExecutable: /private/bin/private-command\nCommand: private-command')
	assert full.contains('/private/open-file') && full.contains('read_bytes: 1234')
	assert full.contains('Resident memory change +4096 B\n')
	assert !rates.contains('Resident memory change') && !rates.contains('4096')
	separated := full.replace('Resident memory change +4096 B\n', '')
	defer { unsafe { separated.free() } }
	assert separated.ends_with(rates)
	assert rates == '\nLatest activity samples\n2.00 since monitoring began\n1.00 since monitoring began\n'
		+ 'GPU engine usage 25.0% (100% = one engine)\nDisk read 64 B/s · Disk write 0 B/s\n'
		+ 'Event wakeups 3.0/s · Dispatches from idle 0/s\n0.00 since monitoring began\n'
}

fn test_activity_resident_memory_changes_follow_verified_live_samples() {
	mut inspector := ActivityInspector{width: 800}
	defer { inspector.close() }
	mut row := ActivityRow{pid: 42, accounting_id: 300, state: `S`, memory_bytes: 32}
	io := ActivityInspectorIoSnapshot{}
	inspector.diagnostics.apply(&row, 1, io, true, none, none, none)
	assert inspector.diagnostics.sample_at(0).resident_change == none
	row.memory_bytes = 48
	inspector.diagnostics.apply(&row, 2, io, true, none, none, none)
	for _ in 0 .. 2 {
		inspector.diagnostics.apply(&row, 2, io, true, none, none, none)
		assert inspector.diagnostics.sample_at(0).resident_change == ?ActivityResidentChange(ActivityResidentChange{bytes: 16})
	}
	inspector.diagnostics.apply(&row, 3, io, true, none, none, none)
	assert inspector.diagnostics.sample_at(0).resident_change == ?ActivityResidentChange(ActivityResidentChange{})
	row.memory_bytes = 0
	inspector.diagnostics.apply(&row, 4, io, true, none, none, none)
	assert inspector.diagnostics.sample_at(0).resident_change == ?ActivityResidentChange(ActivityResidentChange{bytes: 48, decreased: true})
	for at in [u64(0), 3]! {
		inspector.diagnostics.apply(&row, at, io, true, none, none, none)
		assert inspector.diagnostics.count == 4
	}
	inspector.diagnostics.break_rate_interval()
	inspector.diagnostics.apply(&row, 4, io, true, none, none, none)
	inspector.diagnostics.apply(&row, 5, io, true, none, none, none)
	assert inspector.diagnostics.sample_at(0).resident_change == none
	inspector.diagnostics.apply(&row, 6, io, false, none, none, none)
	assert inspector.diagnostics.sample_at(0).resident_change == none
	inspector.diagnostics.apply(&row, 7, io, true, none, none, none)
	assert inspector.diagnostics.sample_at(0).resident_change == none
	row.accounting_id = 0
	inspector.diagnostics.apply(&row, 8, io, true, none, none, none)
	assert inspector.diagnostics.sample_at(0).resident_change == none
	row.accounting_id = 301
	inspector.diagnostics.apply(&row, 9, io, true, none, none, none)
	assert inspector.diagnostics.sample_at(0).resident_change == none
	row.accounting_id = 302
	inspector.diagnostics.apply(&row, 10, io, true, none, none, none)
	assert inspector.diagnostics.sample_at(0).resident_change == none
	row.state = `Z`
	inspector.diagnostics.apply(&row, 11, io, true, none, none, none)
	assert inspector.diagnostics.sample_at(0).resident_change == none
	inspector.rebuild_diagnostics()
	assert inspector.diagnostic_lines.filter(it.starts_with('Resident memory change')) == [
		'Resident memory change -48 B', 'Resident memory change 0 B', 'Resident memory change +16 B']
}

fn test_activity_resident_memory_change_translations_use_drawable_glyphs() {
	prior := desktop_language
	defer { set_desktop_language(prior) }
	fonts := load_fonts()
	mut lines := []string{}
	defer { unsafe { lines.free() } }
	for language in desktop_languages {
		set_desktop_language(language)
		activity_inspector_append_resident_change(mut lines, ActivityResidentChange{bytes: 4096}, max_i32)
		activity_inspector_append_resident_change(mut lines, ActivityResidentChange{bytes: 4096, decreased: true}, max_i32)
		assert lines.len == 2 && lines[0].contains('+4096') && lines[1].contains('-4096')
		for line in lines {
			assert !line.contains('{0}') && !line.starts_with('activity.inspector.')
			for character in line.runes() {
				if character == ` ` { continue }
				for face in fonts {
					glyph := face.glyph_for(u32(character))
					assert glyph.width > 0 && glyph.height > 0, '${language.code()} resident memory change: no glyph for ${character}'
				}
			}
		}
		activity_inspector_free_lines(mut lines)
	}
}

fn test_activity_history_gpu_engine_usage_translations_use_drawable_glyphs() {
	prior := desktop_language
	defer { set_desktop_language(prior) }
	fonts := load_fonts()
	for language in desktop_languages {
		set_desktop_language(language)
		line := tr_fill('activity.inspector.history_gpu_percent', '150')
		defer { unsafe { line.free() } }
		assert line.contains('150') && line.contains('100') && line.contains('%')
		assert !line.contains('{0}')
		for character in line.runes() {
			if character == ` ` { continue }
			for face in fonts {
				glyph := face.glyph_for(u32(character))
				assert glyph.width > 0 && glyph.height > 0, '${language.code()} GPU engine usage: no glyph for ${character}'
			}
		}
	}
}

fn test_activity_history_export_action_is_localized_and_visible_at_narrow_widths() {
	prior := desktop_language
	defer { set_desktop_language(prior) }
	fonts := load_fonts()
	mut inspector := ActivityInspector{}
	defer { inspector.close() }
	overview := inspector.build(320, 240)
	assert activity_views_element(overview, 'activity.inspector.export_rates') == none
	free_tree(overview)
	assert inspector.handle(activity_inspect_diagnostics)
	empty := inspector.build(320, 240)
	disabled := activity_views_element(empty, 'activity.inspector.export_rates') or { panic('missing Save rates') }
	assert !disabled.enabled
	free_tree(empty)
	row := ActivityRow{pid: 42, accounting_id: 300, state: `S`}
	inspector.diagnostics.apply(&row, u64(1), ActivityInspectorIoSnapshot{}, true, none, none, none)
	for language in desktop_languages {
		set_desktop_language(language)
		label := tr('activity.inspector.export_rates')
		assert label != 'activity.inspector.export_rates'
		for character in label.runes() {
			if character == ` ` { continue }
			for face in fonts {
				glyph := face.glyph_for(u32(character))
				assert glyph.width > 0 && glyph.height > 0, '${language.code()} Save rates: no glyph for ${character}'
			}
		}
		for width in [180, 320, 900]! {
			tree := inspector.build(width, 240)
			rates := activity_views_element(tree, 'activity.inspector.export_rates') or { panic('missing Save rates') }
			detailed := activity_views_element(tree, 'activity.inspector.export') or { panic('missing Save report') }
			assert rates.accessibility_label == label && rates.enabled && detailed.enabled
			activity_layout_positive(tree, width, 240)
			activity_layout_disjoint([rates, detailed])
			free_tree(tree)
		}
	}
}

fn test_activity_history_keeps_last_sample_on_exit_and_does_not_follow_reused_pid() {
	mut app := ActivityApp{}
	defer { app.close_app() }
	app.inspector.pid = 42
	app.inspector.accounting_id = 100
	app.inspector.width = 1000
	app.inspector.cgroup = '/workload/team'.clone()
	app.inspector.oom_adjustment = 21
	mut row := ActivityRow{pid: 42, accounting_id: 100, cpu_time_ns: 20, gpu_time_ns: 0}
	app.inspector.diagnostics.apply(&row, 1_000_000_000,
		activity_inspector_io_snapshot('read_bytes: 0\nwrite_bytes: 0\nnet_recv_bytes: 0\nnet_send_bytes: 0\n', true),
		true, u64(3), u64(0), activityproc.ProcessAccounting{
			page_faults: activityproc.ProcessPageFaults{minor: 8}
			cpu_times: activityproc.ProcessCpuTimes{system_ns: 500_000_000}
		})
	row.gpu_time_ns = 250_000_000
	app.inspector.diagnostics.apply(&row, 2_000_000_000,
		activity_inspector_io_snapshot('net_recv_bytes: 0\nnet_send_bytes: 16\nread_bytes: 64\nwrite_bytes: 0\n', true), true,
		u64(3), u64(0), activityproc.ProcessAccounting{
			page_faults: activityproc.ProcessPageFaults{minor: 10}
			cpu_times: activityproc.ProcessCpuTimes{system_ns: 510_000_000}
		})
	app.monitor.process_total = 1
	app.refresh_inspector()
	assert !app.inspector.exited
	app.monitor.rows << ActivityRow{pid: 42, accounting_id: 101, cpu_time_ns: 500, gpu_time_ns: 900_000_000}
	app.refresh_inspector()
	assert app.inspector.exited
	assert app.inspector.oom_adjustment == none
	assert app.inspector.diagnostics.count == 2
	assert app.inspector.diagnostics.sample_at(0).cpu_ns == 20
	assert app.inspector.handle(activity_inspect_diagnostics)
	joined := app.inspector.diagnostic_lines.join('\n')
	defer { unsafe { joined.free() } }
	assert joined.contains('/workload/team')
	assert joined.contains(tr('activity.inspector.exited'))
	assert joined.contains('Disk read 64 B/s · Disk write 0 B/s')
	assert joined.contains('Network received 0 B/s · Network sent 16 B/s')
	assert joined.contains('Minor page faults 2.0/s · Major page faults 0/s')
	assert joined.contains('User CPU 0.00 s · System CPU 0.51 s')
	assert joined.contains('User CPU usage 0% · System CPU usage 1.0%')
	assert joined.contains('GPU engine usage 25.0% (100% = one engine)')
	dispatches := tr_fill('activity.inspector.idle_dispatches', '0')
	defer { unsafe { dispatches.free() } }
	assert joined.contains(dispatches)
}

fn test_activity_history_distinguishes_live_zero_from_unavailable_oom_adjustment() {
	mut inspector := ActivityInspector{ width: 1000, oom_adjustment: 0 }
	defer { inspector.close() }
	zero := tr_fill('activity.inspector.oom_adjustment', '0')
	negative := tr_fill('activity.inspector.oom_adjustment', '-275')
	missing := tr_fill('activity.inspector.oom_adjustment', tr('activity.inspector.not_available'))
	defer { unsafe { zero.free() negative.free() missing.free() } }
	inspector.rebuild_diagnostics()
	assert inspector.diagnostic_lines.contains(zero)
	assert !inspector.diagnostic_lines.contains(missing)
	inspector.oom_adjustment = -275
	inspector.rebuild_diagnostics()
	assert inspector.diagnostic_lines.contains(negative)
	assert !inspector.diagnostic_lines.contains(zero)
	inspector.clear_details()
	inspector.rebuild_diagnostics()
	assert inspector.diagnostic_lines.contains(missing)
	assert !inspector.diagnostic_lines.contains(negative)
	inspector.mark_exited()
	assert !inspector.diagnostic_lines.contains(missing)
}

fn test_activity_resource_group_rejects_incomplete_or_multiline_data() {
	plain := activity_cgroup_path('0::/\n')
	nested := activity_cgroup_path('0::/services/updates\n')
	defer { unsafe {
		plain.free()
		nested.free()
	}
	 }
	assert plain == '/'
	assert nested == '/services/updates'
	assert activity_cgroup_path('0::/missing-newline') == ''
	assert activity_cgroup_path('0::/one\n/another\n') == ''
	assert activity_cgroup_path('0::/escape\x1b\n') == ''
	assert activity_cgroup_path('0::invalid\n') == ''
}
