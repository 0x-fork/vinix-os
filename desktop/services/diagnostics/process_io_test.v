// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import json2

const base_process_io = 'rchar: 10\nwchar:\t20\nread_bytes: 0\nwrite_bytes: 18446744073709551615\n'
const base_process_status = 'State:\tS (sleeping)\nTgid:\t14\nPid:\t14\nThreads:\t2\n'

fn test_process_io_parses_base_counters_and_omits_unavailable_metrics() ! {
	report := parse_process_io(14, base_process_io + 'cancelled_write_bytes: 42\n')!
	assert json2.encode(report) == '{"version":1,"pid":14,"logical_read_bytes":10,"logical_write_bytes":20,"disk_read_bytes":0,"disk_write_bytes":18446744073709551615}'
	full := parse_process_io(14, base_process_io + 'net_recv_bytes: 0\nnet_send_bytes: 750\nevent_wakeups: 85\nidle_dispatches: 200\n')!
	assert full.network_received_bytes? == 0
	assert full.network_sent_bytes? == 750
	assert full.event_wakeups? == 85
	assert full.idle_dispatches? == 200
}

fn test_process_io_rejects_missing_truncated_or_invalid_counters() {
	for data in ['', 'rchar: 2\n', base_process_io.trim_right('\n'), base_process_io + 'rchar: 10\n',
		base_process_io + 'event_wakeups: 1\n'.repeat(100), base_process_io + 'net_recv_bytes: -1\n',
		base_process_io + 'net_recv_bytes: 1 extra\n',
		base_process_io + 'net_recv_bytes: 18446744073709551616\n'] {
		if _ := parse_process_io(14, data) {
			assert false, 'accepted malformed process I/O counters'
		}
	}
}

fn test_process_io_requires_available_leader_identity() ! {
	valid := parse_task_status(base_process_status + 'VinixAccountingId:\t18446744073709551615\n')!
	assert live_process_identity(14, valid)! == max_u64
	invalid := [parse_task_status(base_process_status)!,
		parse_task_status(base_process_status + 'VinixAccountingId:\t0\n')!,
		parse_task_status(base_process_status + 'VinixAccountingId:\t2\nVinixAccountingId:\t2\n')!,
		parse_task_status(base_process_status + 'VinixAccountingId:\t2 3\n')!,
		TaskStatus{ ...valid, tid: 15 }, TaskStatus{ ...valid, pid: 15 },
		TaskStatus{ ...valid, state: 'zombie' }]
	for status in invalid {
		if _ := live_process_identity(14, status) {
			assert false, 'accepted unverified process'
		}
	}
}

fn test_process_io_delta_preserves_zero_and_requires_both_optional_counters() ! {
	before := ProcessIoSample{
		identity: 71
		at_ns:    5_000_000
		report:   ProcessIoReport{
			pid:                    14
			logical_read_bytes:     16
			disk_write_bytes:       8
			network_received_bytes: max_u64 - 5
			event_wakeups:          9
		}
	}
	after := ProcessIoSample{
		identity: 71
		at_ns:    1_006_876_000
		report:   ProcessIoReport{
			pid:                    14
			logical_read_bytes:     22
			disk_write_bytes:       8
			network_received_bytes: max_u64
			network_sent_bytes:     3
		}
	}
	assert json2.encode(process_io_delta(before, after)!) == '{"version":1,"pid":14,"logical_read_bytes":6,"logical_write_bytes":0,"disk_read_bytes":0,"disk_write_bytes":0,"network_received_bytes":5,"elapsed_ms":1001}'
}

fn test_process_io_delta_rejects_process_changes_and_backwards_counters() {
	first_report := ProcessIoReport{ pid: 14, logical_read_bytes: 20, network_sent_bytes: 4 }
	first := ProcessIoSample{ identity: 71, at_ns: 5_000_000, report: first_report }
	later := ProcessIoSample{ ...first, at_ns: 1_100_000_000 }
	for invalid in [first, ProcessIoSample{ ...first, at_ns: 5_000_999 },
		ProcessIoSample{ ...later, identity: 72 },
		ProcessIoSample{ ...later, report: ProcessIoReport{ ...first_report, pid: 15 } },
		ProcessIoSample{ ...later, report: ProcessIoReport{ ...first_report, logical_read_bytes: 1 } },
		ProcessIoSample{ ...later, report: ProcessIoReport{ ...first_report, network_sent_bytes: 0 } }] {
		if _ := process_io_delta(first, invalid) {
			assert false, 'accepted an invalid I/O measurement'
		}
	}
}

fn test_process_io_delta_accepts_only_a_bounded_positive_interval() ! {
	pid, seconds := parse_process_counter_interval(['14', '10'], process_io_delta_syntax, 'I/O')!
	assert pid == 14 && seconds == 10
	for invalid in [['0', '1'], ['4'], ['4', '1', '--system'], ['4', '0'], ['4', '-2'], ['4', '11'],
		['4', '0.5'], ['4/../14', '2']] {
		if _, _ := parse_process_counter_interval(invalid, process_io_delta_syntax, 'I/O') {
			assert false, 'accepted an invalid interval'
		}
	}
}
