// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.processexits
import json2

fn test_exit_export_totals_only_valid_rows_in_an_inclusive_window() ! {
	window := export_uptime(['--uptime-to-ms', '12', '--uptime-from-ms', '10'], process_exit_export_usage)!
	first := processexits.Record{
		pid:            9
		accounting_id:  63
		at_ns:          10_000_000
		cpu_ns:         4
		gpu_ns:         0
		peak_rss_bytes: 2048
		received_bytes: 7
		sent_bytes:     13
		wakeups:        18
	}
	mut totals := ProcessExitTotals{}
	for record in [first,
		processexits.Record{ ...first, at_ns: 12_999_999, status: 0x80 | 11, gpu_ns: max_u64 },
		processexits.Record{ ...first, at_ns: 10_000_001, status: 16 << 8, gpu_ns: 9, peak_rss_bytes: 1024 },
		processexits.Record{ ...first, at_ns: 9_999_999 },
		processexits.Record{ ...first, at_ns: 13_000_000 },
		processexits.Record{ ...first, accounting_id: 0 },
		processexits.Record{ ...first, status: 0x137f }] {
		totals.include(record, window)!
	}
	assert json2.encode(totals) == '{"version":1,"successful_exits":1,"nonzero_exits":1,"signal_deaths":1,"cpu_ns":12,"gpu_samples":2,"gpu_ns":9,"max_peak_rss_bytes":2048,"network_received_bytes":21,"network_sent_bytes":39,"event_wakeups":54}'
}

fn test_exit_export_keeps_unavailable_distinct_from_zero_and_checks_overflow() ! {
	mut totals := ProcessExitTotals{}
	assert json2.encode(totals) == '{"version":1,"successful_exits":0,"nonzero_exits":0,"signal_deaths":0,"cpu_ns":0,"gpu_samples":0,"max_peak_rss_bytes":0,"network_received_bytes":0,"network_sent_bytes":0,"event_wakeups":0}'
	record := processexits.Record{ pid: 9, accounting_id: 63, cpu_ns: max_u64, gpu_ns: max_u64 }
	totals.include(record, UptimeWindow{})!
	assert totals.cpu_ns == max_u64 && totals.gpu_ns == none && totals.gpu_samples == 0
	before := totals
	if _ := totals.include(processexits.Record{ ...record, cpu_ns: 1, gpu_ns: 0 }, UptimeWindow{}) {
		assert false, 'accepted overflow'
	} else {
		assert err.msg() == 'retained process exit totals exceed 64 bits'
	}
	assert totals == before
	totals.include(processexits.Record{ ...record, cpu_ns: 0, gpu_ns: 0 }, UptimeWindow{})!
	assert totals.gpu_ns == ?u64(0) && totals.gpu_samples == 1
}

fn test_exit_export_rejects_scope_path_and_conflicting_bounds() {
	for args in [['--system'], ['/dev/process-exits', '1'],
		['--uptime-from-ms', '4', '--uptime-to-ms', '3'],
		['--uptime-to-ms', '3', '--uptime-to-ms', '4']] {
		if _ := export_process_exits(args) {
			assert false, 'admitted ${args}'
		}
	}
}
