// SPDX-License-Identifier: GPL-2.0-or-later
module mountinventory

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
