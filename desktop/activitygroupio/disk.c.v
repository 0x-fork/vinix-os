// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module activitygroupio

import desktop.activityhistory

#include <unistd.h>

// Vinix accounts for at most 32 devices per group. Each row of io.stat
// or io.max fits in 121 bytes, including its newline.
const disk_controller_devices = 32
pub const disk_stat_read_limit = 4096

pub struct DiskIo {
pub mut:
	read_bytes  u64
	write_bytes u64
	read_ops    u64
	write_ops   u64
}

pub struct DiskDevice {
	id u64
pub:
	bytes u64
}

pub fn (device DiskDevice) major() u64 {
	return device.id >> 20
}

pub fn (device DiskDevice) minor() u64 {
	return device.id & 0xfffff
}

pub struct DiskSnapshot {
pub:
	totals       DiskIo
	top_read     ?DiskDevice
	top_write    ?DiskDevice
}

pub struct DiskRates {
pub:
	read_bytes_per_second  f64
	write_bytes_per_second f64
	read_ops_per_second    f64
	write_ops_per_second   f64
}

// A rollback in either direction invalidates the whole disk interval.
pub fn disk_rates(current DiskIo, previous DiskIo, elapsed_ms u64) ?DiskRates {
	return DiskRates{
		read_bytes_per_second: activityhistory.rate(current.read_bytes, previous.read_bytes, elapsed_ms)?
		write_bytes_per_second: activityhistory.rate(current.write_bytes, previous.write_bytes, elapsed_ms)?
		read_ops_per_second: activityhistory.rate(current.read_ops, previous.read_ops, elapsed_ms)?
		write_ops_per_second: activityhistory.rate(current.write_ops, previous.write_ops, elapsed_ms)?
	}
}

pub struct DiskLimits {
pub:
	devices        int
	byte_rate      bool
	operation_rate bool
}

pub struct DiskDeviceLimits {
	id u64
pub:
	// A zero rate represents the text value max.
	read_bytes_per_second  u64
	write_bytes_per_second u64
	read_ops_per_second    u64
	write_ops_per_second   u64
}

pub fn (device DiskDeviceLimits) major() u64 {
	return device.id >> 20
}

pub fn (device DiskDeviceLimits) minor() u64 {
	return device.id & 0xfffff
}

pub fn (device DiskDeviceLimits) limited() bool {
	return device.read_bytes_per_second != 0 || device.write_bytes_per_second != 0
		|| device.read_ops_per_second != 0 || device.write_ops_per_second != 0
}

pub struct DiskLimitTable {
pub:
	rows  [disk_controller_devices]DiskDeviceLimits
	count int
}

fn disk_device_prefix(line string) ?(u64, int) {
	colon := line.index_u8(`:`)
	if colon < 1 || colon + 1 >= line.len || line[0] < `0` || line[0] > `9` || line[colon + 1] < `0`
		|| line[colon + 1] > `9` {
		return none
	}
	major, end := activityhistory.number(unsafe { tos(line.str, colon) }, 0)?
	minor, start := activityhistory.number(line, colon + 1)?
	if end != colon || major > 0xfff || minor > 0xfffff { return none }
	return (major << 20) | minor, start
}

fn disk_stat_row(line string) ?(u64, DiskIo) {
	device, start := disk_device_prefix(line)?
	mut at := start
	mut values := [4]u64{}
	for index, field in [' rbytes=', ' wbytes=', ' rios=', ' wios=']! {
		begin := at + field.len
		if begin >= line.len || unsafe { tos(line.str + at, field.len) } != field
			|| line[begin] < `0` || line[begin] > `9` {
			return none
		}
		value, next := activityhistory.number(line, begin)?
		values[index] = value
		at = next
	}
	if at != line.len { return none }
	return device, DiskIo{
		read_bytes:  values[0]
		write_bytes: values[1]
		read_ops:    values[2]
		write_ops:   values[3]
	}
}

fn top_disk_device(previous DiskDevice, id u64, bytes u64) DiskDevice {
	if bytes > previous.bytes || (bytes == previous.bytes && id < previous.id) {
		return DiskDevice{id: id, bytes: bytes}
	}
	return previous
}

fn parse_disk_stat(data string) ?DiskSnapshot {
	mut total := DiskIo{}
	mut top_read := DiskDevice{}
	mut top_write := DiskDevice{}
	mut devices := [disk_controller_devices]u64{}
	mut count := 0
	mut start := 0
	for end, byte in data {
		if byte != `\n` { continue }
		if count == devices.len { return none }
		device, io := disk_stat_row(unsafe { tos(data.str + start, end - start) })?
		for index in 0 .. count {
			if devices[index] == device { return none }
		}
		if total.read_bytes > max_u64 - io.read_bytes || total.write_bytes > max_u64 - io.write_bytes
			|| total.read_ops > max_u64 - io.read_ops || total.write_ops > max_u64 - io.write_ops {
			return none
		}
		devices[count] = device
		count++
		total.read_bytes += io.read_bytes
		total.write_bytes += io.write_bytes
		total.read_ops += io.read_ops
		total.write_ops += io.write_ops
		top_read = top_disk_device(top_read, device, io.read_bytes)
		top_write = top_disk_device(top_write, device, io.write_bytes)
		start = end + 1
	}
	if start != data.len { return none }
	return DiskSnapshot{
		totals: total
		top_read: if top_read.bytes > 0 { top_read } else { none }
		top_write: if top_write.bytes > 0 { top_write } else { none }
	}
}

// Report cumulative disk activity for the group and descendants from one read.
pub fn disk_snapshot(directory int, device u64, root_path bool, buffer &u8, capacity int) ?DiskSnapshot {
	if capacity < disk_stat_read_limit { return none }
	if root_path {
		// The global root's empty io.stat is a placeholder. A verified
		// cpu.max can also identify a real group when io.max is unavailable.
		limit := open_verified_control(directory, c'io.max', device) or {
			open_verified_control(directory, c'cpu.max', device)?
		}
		C.close(limit)
	}
	data := verified_control_text(directory, c'io.stat', device, buffer, disk_stat_read_limit)?
	return parse_disk_stat(data)
}

pub fn disk_io(directory int, device u64, root_path bool, buffer &u8, capacity int) ?DiskIo {
	snapshot := disk_snapshot(directory, device, root_path, buffer, capacity)?
	return snapshot.totals
}

fn disk_limit_row(line string) ?DiskDeviceLimits {
	device, start := disk_device_prefix(line)?
	mut at := start
	mut rates := [4]u64{}
	for index, field in [' rbps=', ' wbps=', ' riops=', ' wiops=']! {
		begin := at + field.len
		if begin >= line.len || unsafe { tos(line.str + at, field.len) } != field {
			return none
		}
		if begin + 3 <= line.len && unsafe { tos(line.str + begin, 3) } == 'max' {
			at = begin + 3
			continue
		}
		if line[begin] < `0` || line[begin] > `9` { return none }
		rate, next := activityhistory.number(line, begin)?
		if rate == 0 { return none }
		rates[index] = rate
		at = next
	}
	if at != line.len { return none }
	return DiskDeviceLimits{
		id:                     device
		read_bytes_per_second:  rates[0]
		write_bytes_per_second: rates[1]
		read_ops_per_second:    rates[2]
		write_ops_per_second:   rates[3]
	}
}

fn parse_disk_limit_table(data string) ?DiskLimitTable {
	mut rows := [disk_controller_devices]DiskDeviceLimits{}
	mut count := 0
	mut start := 0
	for end, byte in data {
		if byte != `\n` { continue }
		if count == rows.len { return none }
		row := disk_limit_row(unsafe { tos(data.str + start, end - start) })?
		for index in 0 .. count {
			if rows[index].id == row.id { return none }
		}
		rows[count] = row
		count++
		start = end + 1
	}
	if start != data.len { return none }
	return DiskLimitTable{rows, count}
}

// Keep the sampled table on the stack when Activity Monitor builds its summary.
fn (table DiskLimitTable) summary() DiskLimits {
	mut limited_devices := 0
	mut byte_rate := false
	mut operation_rate := false
	for index in 0 .. table.count {
		row := table.rows[index]
		row_bytes := row.read_bytes_per_second != 0 || row.write_bytes_per_second != 0
		row_ops := row.read_ops_per_second != 0 || row.write_ops_per_second != 0
		if row_bytes || row_ops { limited_devices++ }
		byte_rate = byte_rate || row_bytes
		operation_rate = operation_rate || row_ops
	}
	return DiskLimits{limited_devices, byte_rate, operation_rate}
}

// Read every local device limit from one verified io.max control.
pub fn disk_limit_table(directory int, device u64, buffer &u8, capacity int) ?DiskLimitTable {
	if capacity < disk_stat_read_limit { return none }
	data := verified_control_text(directory, c'io.max', device, buffer, disk_stat_read_limit)?
	return parse_disk_limit_table(data)
}

// Report the local finite device count and rate types from one io.max read.
pub fn disk_limits(directory int, device u64, buffer &u8, capacity int) ?DiskLimits {
	table := disk_limit_table(directory, device, buffer, capacity)?
	return table.summary()
}
