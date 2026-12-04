// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module activityproc

import desktop.activityhistory

const proc_limits_read_limit = 4096

pub struct ResourceLimit {
pub:
	value     u64
	unlimited bool
}

pub struct ResourceLimits {
pub:
	soft ResourceLimit
	hard ResourceLimit
}

pub struct ProcessLimits {
pub:
	open_files    ?ResourceLimits
	locked_memory ?ResourceLimits
	address_space ?ResourceLimits
}

fn after_space(line string, start int) int {
	mut at := start
	for at < line.len && (line[at] == ` ` || line[at] == `\t`) {
		at++
	}
	return at
}

fn limit_column(line string, start int) ?(ResourceLimit, int) {
	pos := after_space(line, start)
	if pos == start || pos == line.len { return none }
	unlimited := 'unlimited'
	tail := unsafe { tos(&u8(line.str) + pos, line.len - pos) }
	if tail.starts_with(unlimited) {
		return ResourceLimit{unlimited: true}, pos + unlimited.len
	}
	value, end := activityhistory.number(line, pos)?
	return ResourceLimit{value: value}, end
}

fn limit_pair(line string, label string, unit string) ?ResourceLimits {
	soft, after_soft := limit_column(line, label.len)?
	hard, after_hard := limit_column(line, after_soft)?
	unit_start := after_space(line, after_hard)
	if unit_start == after_hard || unit_start + unit.len > line.len { return none }
	tail := unsafe { tos(&u8(line.str) + unit_start, line.len - unit_start) }
	if !tail.starts_with(unit) || after_space(tail, unit.len) != tail.len { return none }
	if !hard.unlimited && (soft.unlimited || soft.value > hard.value) { return none }
	return ResourceLimits{soft: soft, hard: hard}
}

// Read the selected rows from one complete /proc/PID/limits snapshot. A bad
// row or duplicate invalidates only that resource.
pub fn process_limits(text string) ProcessLimits {
	if text.len == 0 || text.len >= proc_limits_read_limit || text[text.len - 1] != `\n` {
		return ProcessLimits{}
	}
	labels := ['Max open files', 'Max locked memory', 'Max address space']!
	units := ['files', 'bytes', 'bytes']!
	mut limits := [3]?ResourceLimits{}
	mut found := [3]bool{}
	mut start := 0
	for end := 0; end < text.len; end++ {
		if text[end] != `\n` { continue }
		raw_line := unsafe { tos(&u8(text.str) + start, end - start) }
		start = end + 1
		first := after_space(raw_line, 0)
		line := unsafe { tos(&u8(raw_line.str) + first, raw_line.len - first) }
		for index, label in labels {
			if !line.starts_with(label) { continue }
			limits[index] = if found[index] { none } else { limit_pair(line, label, units[index]) }
			found[index] = true
			break
		}
	}
	return ProcessLimits{open_files: limits[0], locked_memory: limits[1], address_space: limits[2]}
}

// VmLck is a kernel count in KiB. Require the complete, unique field and
// preserve zero as an actual value.
pub fn locked_memory_bytes(status string) ?u64 {
	if status.len == 0 || status[status.len - 1] != `\n` { return none }
	label := 'VmLck:'
	mut result := ?u64(none)
	mut start := 0
	for end := 0; end < status.len; end++ {
		if status[end] != `\n` { continue }
		line := unsafe { tos(&u8(status.str) + start, end - start) }
		start = end + 1
		if !line.starts_with(label) { continue }
		if result != none { return none }
		pos := after_space(line, label.len)
		value, after_value := activityhistory.number(line, pos)?
		unit_start := after_space(line, after_value)
		if unit_start == after_value || unit_start + 2 > line.len || line[unit_start] != `k`
			|| line[unit_start + 1] != `B` || after_space(line, unit_start + 2) != line.len
			|| value > max_u64 / 1024 {
			return none
		}
		result = value * 1024
	}
	return result
}
