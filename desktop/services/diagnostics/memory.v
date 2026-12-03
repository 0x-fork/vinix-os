// SPDX-License-Identifier: GPL-2.0-or-later
module main

import desktop.activityhistory
import os

const meminfo_limit = 8192
const meminfo_fields = ['MemTotal', 'MemFree', 'MemAvailable', 'Cached', 'Slab', 'SwapTotal', 'SwapFree',
	'Zswap', 'Zswapped', 'VinixPageouts', 'VinixRefaults', 'VinixSwapErrors', 'VinixMemoryPressure']!

enum MemoryField {
	total
	free
	available
	cached
	slab
	swap_total
	swap_free
	compressed
	uncompressed
	pageouts
	refaults
	io_errors
	pressure
}

const memory_field_count = int(MemoryField.pressure) + 1

struct MemoryReport {
	version         int = 1
	total_bytes     u64
	free_bytes      u64
	available_bytes ?u64
	cached_bytes    ?u64
	slab_bytes      ?u64
	pressure        ?string
	swap            ?SwapReport
}

struct SwapReport {
	total_bytes        u64
	free_bytes         u64
	compressed_bytes   ?u64
	uncompressed_bytes ?u64
	pageouts           ?u64
	refaults           ?u64
	io_errors          ?u64
}

fn memory_value(text string, kibibytes bool) !u64 {
	value, end := activityhistory.number(text, 0) or { return error('invalid memory field value') }
	mut suffix := end
	for suffix < text.len && text[suffix] in [` `, `\t`]! { suffix++ }
	if !kibibytes && suffix == text.len { return value }
	if kibibytes && suffix > end && text.len - suffix == 2 && text[suffix] == `k`
		&& text[suffix + 1] == `B` && value <= max_u64 / 1024 {
		return value * 1024
	}
	return error('invalid memory field unit or value out of range')
}

fn memory_report(data string) !MemoryReport {
	if data.len > meminfo_limit || !data.ends_with('\n') {
		return error('incomplete or oversized memory snapshot')
	}
	mut values := [memory_field_count]?u64{}
	mut start := 0
	for end, ch in data {
		if ch != `\n` { continue }
		row := unsafe { tos(data.str + start, end - start) }
		start = end + 1
		colon := row.index_u8(`:`)
		if colon < 0 { continue }
		key := unsafe { tos(row.str, colon) }
		for i, name in meminfo_fields {
			if name != key { continue }
			if values[i] != none { return error('duplicate memory field ${name}') }
			value := unsafe { tos(row.str + colon + 1, row.len - colon - 1) }
			values[i] = memory_value(value, i < int(MemoryField.pageouts))!
			break
		}
	}
	total := values[int(MemoryField.total)] or { return error('memory total is unavailable') }
	free := values[int(MemoryField.free)] or { return error('free memory is unavailable') }
	available := values[int(MemoryField.available)]
	if total == 0 || free > total || (available or { u64(0) }) > total {
		return error('inconsistent memory counters')
	}
	swap_total := values[int(MemoryField.swap_total)]
	swap_free := values[int(MemoryField.swap_free)]
	mut swap := ?SwapReport(none)
	if swap_total != none || swap_free != none {
		capacity := swap_total or { return error('swap total is unavailable') }
		unused := swap_free or { return error('free swap is unavailable') }
		if unused > capacity { return error('inconsistent swap counters') }
		swap = SwapReport{
			total_bytes:        capacity
			free_bytes:         unused
			compressed_bytes:   values[int(MemoryField.compressed)]
			uncompressed_bytes: values[int(MemoryField.uncompressed)]
			pageouts:           values[int(MemoryField.pageouts)]
			refaults:           values[int(MemoryField.refaults)]
			io_errors:          values[int(MemoryField.io_errors)]
		}
	}
	pressure := match values[int(MemoryField.pressure)] or { max_u64 } {
		0 { ?string('normal') }
		1 { ?string('high') }
		2 { ?string('critical') }
		else { none }
	}
	return MemoryReport{
		total_bytes:     total
		free_bytes:      free
		available_bytes: available
		cached_bytes:    values[int(MemoryField.cached)]
		slab_bytes:      values[int(MemoryField.slab)]
		pressure:        pressure
		swap:            swap
	}
}

fn read_memory_report() !MemoryReport {
	mut file := os.open('/proc/meminfo')!
	defer { file.close() }
	mut data := [meminfo_limit + 1]u8{}
	mut length := 0
	for length < data.len {
		count := file.read_into_ptr(unsafe { &data[length] }, data.len - length) or {
			if err is os.Eof { break }
			return err
		}
		if count == 0 { break }
		length += count
	}
	return memory_report(unsafe { tos(&data[0], length) })
}
