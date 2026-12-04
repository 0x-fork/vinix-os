// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.processexits
import json2

fn test_process_exit_keeps_final_counters_and_distinguishes_zero_gpu() {
	raw := processexits.Record{
		pid: 17
		accounting_id: max_u64
		at_ns: 19_123_456
		cpu_ns: max_u64 - 1
		peak_rss_bytes: 32768
		received_bytes: 43
		sent_bytes: 101
		wakeups: 7
	}
	normal := process_exit_reading(raw) or { panic('lost normal exit') }
	signaled := process_exit_reading(processexits.Record{...raw, status: 0x80 | 11, gpu_ns: max_u64}) or {
		panic('lost signal death')
	}
	report := ProcessExitReport{exits: [normal, signaled]}
	defer { report.release() }
	assert json2.encode(report) == '{"version":1,"exits":[{"pid":17,"accounting_id":"18446744073709551615","uptime_ms":19,"exit_code":0,"cpu_ns":18446744073709551614,"gpu_ns":0,"peak_rss_bytes":32768,"network_received_bytes":43,"network_sent_bytes":101,"event_wakeups":7},{"pid":17,"accounting_id":"18446744073709551615","uptime_ms":19,"signal":11,"cpu_ns":18446744073709551614,"peak_rss_bytes":32768,"network_received_bytes":43,"network_sent_bytes":101,"event_wakeups":7}]}'
}

fn test_process_exit_omits_invalid_rows_and_refuses_overrides() {
	base := processexits.Record{pid: 17, accounting_id: 42}
	for invalid in [processexits.Record{...base, pid: 0},
		processexits.Record{...base, accounting_id: 0}, processexits.Record{...base, status: 0x137f}] {
		assert process_exit_reading(invalid) == none
	}
	assert json2.encode(ProcessExitReport{}) == '{"version":1,"exits":[]}'
	for arg in ['/dev/process-exits', '--system'] {
		if _ := read_process_exits([arg]) { assert false, 'accepted ${arg}' } else {
			assert err.msg() == 'usage: vinix-diagnostics process-exits-json'
		}
	}
}
