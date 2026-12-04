// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module volumecli

@[direct_array_access]
fn status_json_for_test(result &Status) string {
	mut output := [status_json_capacity]char{}
	length := format_status_json(result, &output[0], sizeof(output))
	assert length > 0 && length < output.len
	return unsafe { tos_clone(&u8(&output[0])) }
}

fn test_status_json_formats_geometry_flags_and_counters() {
	snapshot := Status{
		bytes:       8192
		sector:      512
		flags:       1 | 4 | 8 | 64
		reads:       4
		writes:      7
		read_bytes:  2048
		write_bytes: 3584
		flushes:     2
		errors:      1
		last_error:  5
		disk_id:     4095
		start:       1048576
		slot:        0
		generation:  3
	}
	assert status_json_for_test(&snapshot) == '{"version":1,"size_bytes":8192,"sector_bytes":512,"disk_id":4095,"offset_bytes":1048576,"slot":0,"generation":3,' +
		'"read_only":true,"offline":false,"supports_flush":true,"logical_volume":true,"uses_parent_counters":false,"supports_discard":false,"encrypted":true,' +
		'"reads":4,"writes":7,"read_bytes":2048,"write_bytes":3584,"flushes":2,"errors":1,"last_error":5}\n'
}

fn test_status_json_preserves_unsigned_counts_and_no_mapper_slot() {
	maximum := u64(-1)
	snapshot := Status{
		bytes:       maximum
		sector:      maximum
		flags:       2 | 16 | 32
		reads:       maximum
		writes:      maximum
		read_bytes:  maximum
		write_bytes: maximum
		flushes:     maximum
		errors:      maximum
		last_error:  maximum
		disk_id:     maximum
		start:       maximum
		slot:        maximum
		generation:  maximum
	}
	output := status_json_for_test(&snapshot)
	assert output.contains('"slot":null')
	assert output.contains('"read_only":false,"offline":true,"supports_flush":false,"logical_volume":false,"uses_parent_counters":true,"supports_discard":true,"encrypted":false')
	assert output.count('18446744073709551615') == 12
}
