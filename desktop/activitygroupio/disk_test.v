// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module activitygroupio

import os

fn test_disk_io_accepts_empty_and_aggregates_distinct_devices() {
	assert parse_disk_stat('')? == DiskSnapshot{}
	assert parse_disk_stat('254:0 rbytes=4096 wbytes=0 rios=1 wios=0\n254:16 rbytes=0 wbytes=8192 rios=0 wios=2\n')?.totals ==
		DiskIo{ read_bytes: 4096, write_bytes: 8192, read_ops: 1, write_ops: 2 }
	mut full := ''
	for device in 0 .. disk_controller_devices {
		full += '4095:${1048575 - device} rbytes=1 wbytes=2 rios=3 wios=4\n'
	}
	assert parse_disk_stat(full)?.totals == DiskIo{
		read_bytes:  disk_controller_devices
		write_bytes: 2 * disk_controller_devices
		read_ops:    3 * disk_controller_devices
		write_ops:   4 * disk_controller_devices
	}
	assert parse_disk_stat(full + '0:0 rbytes=0 wbytes=0 rios=0 wios=0\n') == none
	assert parse_disk_stat('8:0 rbytes=0 wbytes=0 rios=18446744073709551615 wios=18446744073709551615\n')? == DiskSnapshot{ totals:
		DiskIo{ read_ops: max_u64, write_ops: max_u64 }
	}
}

fn test_disk_devices_rank_each_direction_by_bytes_with_a_numeric_tie_break() {
	read := '254:16 rbytes=4096 wbytes=64 rios=1 wios=1\n'
	write := '254:1 rbytes=64 wbytes=8192 rios=3 wios=1\n'
	tied_read := '8:4 rbytes=4096 wbytes=0 rios=1 wios=0\n'
	tied_write := '254:11 rbytes=0 wbytes=8192 rios=0 wios=2\n'
	stats := parse_disk_stat(read + write + tied_read + tied_write)?
	assert stats == parse_disk_stat(tied_write + tied_read + write + read)?
	assert stats.top_read?.major() == 8 && stats.top_read?.minor() == 4
	assert stats.top_write?.major() == 254 && stats.top_write?.minor() == 1
	assert stats.top_read?.bytes == 4096 && stats.top_write?.bytes == 8192
	zero_id := parse_disk_stat('0:0 rbytes=1 wbytes=0 rios=1 wios=0\n')?
	assert zero_id.top_read?.major() == 0 && zero_id.top_read?.minor() == 0
	assert zero_id.top_write == none
}

fn test_disk_io_refuses_invalid_incomplete_and_overflowing_snapshots() {
	for invalid in ['\n', '8:0 rbytes=1 wbytes=2 rios=3 wios=4',
		'4096:0 rbytes=0 wbytes=0 rios=0 wios=0\n', '8:1048576 rbytes=0 wbytes=0 rios=0 wios=0\n',
		'8:0 rbytes=-1 wbytes=2 rios=3 wios=4\n', '8:0 rbytes=1 wbytes=2 rios=3 wios=4 extra=5\n',
		'8:0 rbytes=1 wbytes=2 rios=3\n', '8:0 rbytes=1 wbytes=2 rbytes=3 wios=4\n',
		'8:0 rbytes=18446744073709551616 wbytes=0 rios=0 wios=0\n',
		'8:0 rbytes=0 wbytes=18446744073709551615 rios=0 wios=0\n8:1 rbytes=0 wbytes=1 rios=0 wios=1\n',
		'8:0 rbytes=0 wbytes=0 rios=18446744073709551616 wios=0\n',
		'8:0 rbytes=1 wbytes=0 rios=18446744073709551615 wios=0\n8:1 rbytes=1 wbytes=0 rios=1 wios=0\n',
		'8:0 rbytes=0 wbytes=1 rios=0 wios=18446744073709551615\n8:1 rbytes=0 wbytes=1 rios=0 wios=1\n',
		'8:0 rbytes=1 wbytes=2 rios=3 wios=4\n08:0 rbytes=2 wbytes=3 rios=4 wios=5\n'] {
		assert parse_disk_stat(invalid) == none
	}
}

fn test_disk_rates_use_elapsed_time_and_reject_counter_rollbacks() {
	before := DiskIo{ read_bytes: 100, write_bytes: 100, read_ops: 4, write_ops: 4 }
	after := DiskIo{ read_bytes: 3172, write_bytes: 6244, read_ops: 5, write_ops: 6 }
	assert disk_rates(after, before, 1500)? == DiskRates{
		read_bytes_per_second: 2048
		write_bytes_per_second: 4096
		read_ops_per_second: 1000.0 / 1500.0
		write_ops_per_second: 2000.0 / 1500.0
	}
	assert disk_rates(after, after, 133)? == DiskRates{}
	assert disk_rates(after, before, 0) == none
	assert disk_rates(DiskIo{...after, read_bytes: 99}, before, 1500) == none
	assert disk_rates(DiskIo{...after, write_bytes: 99}, before, 1500) == none
	assert disk_rates(DiskIo{...after, read_ops: 3}, before, 1500) == none
	assert disk_rates(DiskIo{...after, write_ops: 3}, before, 1500) == none
	// Subtract before conversion so adjacent values near the counter limit
	// retain their exact difference. Scale in f64 to avoid integer overflow.
	limit := DiskIo{read_bytes: max_u64, write_bytes: max_u64, read_ops: max_u64, write_ops: max_u64}
	adjacent := DiskIo{
		read_bytes: max_u64 - 1
		write_bytes: max_u64 - 2
		read_ops: max_u64 - 2
		write_ops: max_u64 - 1
	}
	assert disk_rates(limit, adjacent, 1)? == DiskRates{1000, 2000, 2000, 1000}
	assert disk_rates(limit, DiskIo{}, 1)?.write_ops_per_second == f64(max_u64) * 1000.0
}

fn test_disk_io_checks_the_control_device_and_buffer_size() ! {
	root := os.join_path(os.temp_dir(), 'vinix-group-disk-${os.getpid()}')
	os.mkdir(root)!
	defer { os.rmdir_all(root) or {} }
	path := root + '/io.stat'
	os.write_file(path, '1:0 rbytes=4096 wbytes=8192 rios=1 wios=2\n')!
	device := u64(os.stat(path)!.dev)
	directory := open_directory(root)
	assert directory >= 0
	defer { C.close(directory) }
	mut buffer := [disk_stat_read_limit]u8{}
	assert disk_io(directory, device, false, &buffer[0], buffer.len)? ==
		DiskIo{ read_bytes: 4096, write_bytes: 8192, read_ops: 1, write_ops: 2 }
	assert disk_snapshot(directory, device, false, &buffer[0], buffer.len)?.top_write?.bytes == 8192
	assert disk_io(directory, device + 1, false, &buffer[0], buffer.len) == none
	assert disk_io(directory, device, false, &buffer[0], buffer.len - 1) == none
}

fn parse_disk_limits(data string) ?DiskLimits {
	table := parse_disk_limit_table(data)?
	return table.summary()
}

fn test_disk_limits_count_each_device_once_and_track_rate_types() {
	assert parse_disk_limits('')? == DiskLimits{}
	assert parse_disk_limits('8:0 rbps=max wbps=max riops=max wiops=max\n')? == DiskLimits{}
	assert parse_disk_limits('8:0 rbps=65536 wbps=max riops=100 wiops=max\n8:1 rbps=max wbps=1 riops=max wiops=max\n8:2 rbps=max wbps=max riops=max wiops=400\n')? == DiskLimits{3, true, true}
	assert parse_disk_limits('8:0 rbps=65536 wbps=max riops=100 wiops=max\n')? == DiskLimits{1, true, true}
	assert parse_disk_limits('8:0 rbps=max wbps=1 riops=max wiops=max\n')? == DiskLimits{1, true, false}
	assert parse_disk_limits('8:0 rbps=max wbps=max riops=1024 wiops=max\n')? == DiskLimits{1, false, true}
	mut full := ''
	for index in 0 .. disk_controller_devices {
		full += '4095:${1048575 - index} rbps=18446744073709551615 wbps=18446744073709551615 riops=18446744073709551615 wiops=18446744073709551615\n'
	}
	assert full.len < disk_stat_read_limit
	assert parse_disk_limits(full)? == DiskLimits{disk_controller_devices, true, true}
	assert parse_disk_limits(full + '8:0 rbps=max wbps=max riops=max wiops=1\n') == none
}

fn test_disk_limit_table_retains_rates_for_each_device() ! {
	table := parse_disk_limit_table('4095:1048575 rbps=18446744073709551615 wbps=max riops=22 wiops=max\n8:1 rbps=max wbps=33 riops=max wiops=44\n8:2 rbps=max wbps=max riops=max wiops=max\n')?
	assert table.count == 3
	assert table.rows[0].major() == 4095 && table.rows[0].minor() == 1048575
	assert table.rows[0].read_bytes_per_second == max_u64
	assert table.rows[0].read_ops_per_second == 22
	assert table.rows[0].write_bytes_per_second == 0 && table.rows[0].write_ops_per_second == 0
	assert table.rows[1].major() == 8 && table.rows[1].minor() == 1
	assert table.rows[1].write_bytes_per_second == 33 && table.rows[1].write_ops_per_second == 44
	assert table.rows[1].read_bytes_per_second == 0 && table.rows[1].read_ops_per_second == 0
	assert !table.rows[2].limited()
}

fn test_disk_limits_refuse_ambiguous_or_incomplete_rows() {
	for invalid in ['\n', '8:0 rbps=max wbps=max riops=max wiops=1',
		'4096:0 rbps=1 wbps=max riops=max wiops=max\n',
		'8:1048576 rbps=1 wbps=max riops=max wiops=max\n',
		'8:0 rbps=0 wbps=max riops=max wiops=max\n',
		'8:0 rbps=-1 wbps=max riops=max wiops=max\n',
		'8:0 rbps=18446744073709551616 wbps=max riops=max wiops=max\n',
		'8:0 rbps=max wbps=max riops=max\n',
		'8:0 rbps=1 rbps=2 riops=max wiops=max\n',
		'8:0 rbps=1 wbps=2 riops=max wiops=max unit=ms\n',
		'8:0 rbps=maximum wbps=max riops=max wiops=1\n',
		'8:0 rbps=1 wbps=max riops=max wiops=max\n08:00 rbps=max wbps=1 riops=max wiops=max\n'] {
		assert parse_disk_limit_table(invalid) == none
	}
}

fn test_disk_limits_require_a_verified_control() ! {
	root := os.join_path(os.temp_dir(), 'vinix-group-disk-limit-${os.getpid()}')
	os.mkdir(root)!
	defer { os.rmdir_all(root) or {} }
	path := root + '/io.max'
	device := u64(os.stat(root)!.dev)
	directory := open_directory(root)
	assert directory >= 0
	defer { C.close(directory) }
	mut buffer := [disk_stat_read_limit]u8{}
	assert disk_limits(directory, device, &buffer[0], buffer.len) == none
	os.write_file(path, '')!
	assert disk_limits(directory, device, &buffer[0], buffer.len)? == DiskLimits{}
	os.write_file(path, '8:0 rbps=max wbps=max riops=1 wiops=max\n')!
	assert disk_limits(directory, device, &buffer[0], buffer.len)? == DiskLimits{1, false, true}
	assert disk_limits(directory, device + 1, &buffer[0], buffer.len) == none
	assert disk_limits(directory, device, &buffer[0], buffer.len - 1) == none
	os.rename(path, path + '.moved')!
	os.symlink(path + '.moved', path)!
	assert disk_limits(directory, device, &buffer[0], buffer.len) == none
	os.rm(path)!
	os.write_file(path, 'x'.repeat(buffer.len))!
	assert disk_limits(directory, device, &buffer[0], buffer.len) == none
}
