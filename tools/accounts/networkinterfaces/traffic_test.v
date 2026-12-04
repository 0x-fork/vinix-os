// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module networkinterfaces

import json2
import os
import rand

const traffic_header = 'Inter-|   Receive   |  Transmit\n face |bytes packets errs drop fifo frame compressed multicast|bytes packets errs drop fifo colls carrier compressed\n'
const loopback_row = '    lo: 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0\n'
const ethernet_row = '  eth0: 18446744073709551615 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16\n'

fn test_traffic_counters_keep_the_kernel_column_order_and_unsigned_width() ! {
	inventory := parse_traffic(traffic_header + loopback_row + ethernet_row)!
	assert inventory.version == 1
	assert inventory.interfaces.len == 2
	assert inventory.interfaces[0] == TrafficInterface{ name: 'lo' }
	assert json2.encode(inventory.interfaces[1]) == '{"name":"eth0","receive":{"bytes":18446744073709551615,"packets":2,"errors":3,"dropped":4,"fifo":5,"frame":6,"compressed":7,"multicast":8},"transmit":{"bytes":9,"packets":10,"errors":11,"dropped":12,"fifo":13,"collisions":14,"carrier":15,"compressed":16}}'
	empty := parse_traffic(traffic_header)!
	assert json2.encode(empty) == '{"version":1,"interfaces":[]}'
}

fn test_traffic_snapshot_refuses_invalid_columns_counters_and_rows() {
	for source in [
		'',
		traffic_header.replace('Transmit', 'Other') + loopback_row,
		traffic_header.replace('errs drop', 'drop errs') + loopback_row,
		traffic_header + loopback_row.trim_space(),
		traffic_header + loopback_row + loopback_row,
		traffic_header + loopback_row + ethernet_row.replace('eth0:', 'bad/name:'),
		traffic_header + loopback_row + ethernet_row.replace('eth0:', 'bad name:'),
		traffic_header + loopback_row + ethernet_row.replace('eth0:', 'eth0'),
		traffic_header + loopback_row + ethernet_row.replace('15 16', '15'),
		traffic_header + loopback_row + ethernet_row.replace('15 16', '15 16 17'),
		traffic_header + loopback_row + ethernet_row.replace('15 16', '15 -16'),
		traffic_header + loopback_row + ethernet_row.replace('15 16', '15 +16'),
		traffic_header + loopback_row + ethernet_row.replace('15 16', '15 0x10'),
		traffic_header + loopback_row + ethernet_row.replace('18446744073709551615', '18446744073709551616'),
	] {
		if _ := parse_traffic(source) {
			assert false, 'accepted a malformed traffic snapshot'
		}
	}
}

fn test_traffic_snapshot_refuses_oversized_input() ! {
	dir := os.join_path(os.temp_dir(), 'vinix-traffic-${rand.uuid_v4()}')
	os.mkdir_all(dir, mode: 0o700)!
	defer { os.rmdir_all(dir) or {} }
	path := os.join_path(dir, 'counters')
	os.write_file(path, traffic_header + loopback_row)!
	assert read_traffic_file(path)!.interfaces[0].name == 'lo'
	os.write_file(path, ' '.repeat(traffic_limit + 1))!
	read_traffic_file(path) or {
		assert err.msg() == 'network traffic snapshot exceeds the size limit'
		return
	}
	assert false, 'accepted an oversized traffic snapshot'
}
