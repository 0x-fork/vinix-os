// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module mountinventory

import time

fn test_capacity_preserves_reserved_space_and_read_only_state() ! {
	report := capacity_from_stats(4096, 100, 60, 48, true)!
	assert report.version == 1
	assert report.allocation_unit_bytes == 4096
	assert report.total_bytes == 409600
	assert report.free_bytes == 245760
	assert report.available_bytes == 196608
	assert report.read_only
	assert capacity_from_stats(4096, 0, 0, 0, false)!.total_bytes == 0
	assert capacity_from_stats(1, ~u64(0), 0, 0, false)!.total_bytes == ~u64(0)
}

fn test_capacity_rejects_inconsistent_counts_and_integer_overflow() {
	for data in [[u64(0), 1, 1, 1], [u64(1), 5, 6, 4], [u64(1), 5, 4, 5],
		[u64(2), ~u64(0) / 2 + 1, 0, 0]] {
		if _ := capacity_from_stats(data[0], data[1], data[2], data[3], false) {
			assert false, 'accepted invalid capacity ${data}'
		}
	}
}

fn test_capacity_reads_a_real_directory_and_refuses_invalid_paths() ! {
	report := read_capacity('.')!
	assert report.allocation_unit_bytes > 0
	assert report.total_bytes > 0
	for path in ['', '/dev/null/nonexistent', '.\0ignored'] {
		if _ := read_capacity(path) {
			assert false, 'accepted invalid path ${path}'
		}
	}
}

fn test_capacity_interval_preserves_both_unsigned_snapshots() ! {
	before := capacity_from_stats(1, ~u64(0), ~u64(0) - 3, 6, false)!
	after := capacity_from_stats(1, ~u64(0), 0, 0, true)!
	initial := CapacitySample{at_ns: u64(time.second), capacity: before}
	last := CapacitySample{at_ns: initial.at_ns + 2468 * u64(time.millisecond), capacity: after}
	report := capacity_interval_report(initial, last)!
	assert report.version == 1 && report.elapsed_ms == 2468
	assert report.before == before && report.after == after
	for invalid in [initial.at_ns - 1, initial.at_ns, initial.at_ns + 1] {
		if _ := capacity_interval_report(initial, CapacitySample{...last, at_ns: invalid}) {
			assert false, 'accepted an invalid interval clock'
		}
	}
}

fn test_capacity_interval_accepts_only_bounded_whole_seconds() ! {
	assert capacity_interval_seconds('1')! == 1
	assert capacity_interval_seconds('10')! == 10
	for invalid in ['', '0', '11', '1.5', '1 ', '-1', '+1', '18446744073709551616'] {
		if _ := capacity_interval_seconds(invalid) {
			assert false, 'accepted an invalid capacity sampling duration'
		}
	}
}
