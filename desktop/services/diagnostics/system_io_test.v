// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import json2

const system_io_fixture = 'net_sent_unknown: 88\nnet_recv_bytes: 4\ndisk_write_bytes: 1\nnet_send_bytes: 2\ndisk_read_bytes: 0\n'

fn test_system_io_parses_out_of_order_counters() ! {
	assert parse_system_io(system_io_fixture)! == [u64(0), 1, 4, 2]!
	max := system_io_fixture.replace('disk_read_bytes: 0', 'disk_read_bytes: 18446744073709551615')
	assert parse_system_io(max)![0] == max_u64
}

fn test_system_io_refuses_missing_duplicate_and_invalid_counters() {
	for damaged in ['', system_io_fixture.trim_right('\n'), 'net_recv_bytes: 4\n',
		'spare: 0\n'.repeat(system_io_limit), system_io_fixture + 'disk_read_bytes: 0\n',
		system_io_fixture.replace('net_send_bytes: 2', 'net_send_bytes: -2'),
		system_io_fixture.replace('net_send_bytes: 2', 'net_send_bytes: 18446744073709551616'),
		system_io_fixture.replace('net_send_bytes: 2', 'net_send_bytes: 2 bytes')] {
		if _ := parse_system_io(damaged) {
			assert false, 'accepted invalid system I/O counters'
		}
	}
}

fn test_system_io_reports_exact_byte_changes_and_elapsed_time() ! {
	before := SystemIoSample{ at_ns: 5_000_000, counters: [u64(3), 6, 7, 9]! }
	after := SystemIoSample{ at_ns: 1_006_000_000, counters: [u64(3), 7, 23, max_u64]! }
	assert json2.encode(system_io_report(before, after)!) == '{"version":1,"elapsed_ms":1001,"disk_read_bytes":0,"disk_write_bytes":1,"network_received_bytes":16,"network_sent_bytes":18446744073709551606}'
}

fn test_system_io_declines_invalid_intervals_and_counter_resets() {
	before := SystemIoSample{ at_ns: 5_000_000, counters: [u64(3), 6, 7, 9]! }
	later := SystemIoSample{ ...before, at_ns: 1_006_000_000 }
	for after in [before, SystemIoSample{ ...before, at_ns: 5_000_999 },
		SystemIoSample{ ...later, counters: [u64(2), 6, 7, 9]! },
		SystemIoSample{ ...later, counters: [u64(3), 6, 7, 5]! }] {
		if _ := system_io_report(before, after) {
			assert false, 'accepted an invalid system I/O interval'
		}
	}
	for args in [[]string{}, ['0'], ['-1'], ['1.5'], ['11'], ['10', '/tmp/activity_io']] {
		if _ := sample_system_io(args) {
			assert false, 'accepted an invalid system I/O argument'
		}
	}
}
