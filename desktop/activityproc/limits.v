// SPDX-License-Identifier: GPL-2.0-or-later
module activityproc

import desktop.activityhistory

const proc_limits_read_limit = 4096

pub struct OpenFileLimit {
pub:
	value     u64
	unlimited bool
}

pub struct OpenFileLimits {
pub:
	soft OpenFileLimit
	hard OpenFileLimit
}

fn after_space(line string, start int) int {
	mut at := start
	for at < line.len && (line[at] == ` ` || line[at] == `\t`) {
		at++
	}
	return at
}

fn limit_column(line string, start int) ?(OpenFileLimit, int) {
	pos := after_space(line, start)
	if pos == start || pos == line.len { return none }
	unlimited := 'unlimited'
	tail := unsafe { tos(&u8(line.str) + pos, line.len - pos) }
	if tail.starts_with(unlimited) {
		return OpenFileLimit{unlimited: true}, pos + unlimited.len
	}
	value, end := activityhistory.number(line, pos)?
	return OpenFileLimit{value: value}, end
}

// Parse the single Linux-style RLIMIT_NOFILE row from a complete procfs read.
// Other resource limits are irrelevant to the Files inspector.
pub fn open_file_limits(text string) ?OpenFileLimits {
	if text.len == 0 || text.len >= proc_limits_read_limit || text[text.len - 1] != `\n` { return none }
	label := 'Max open files'
	unit := 'files'
	mut limits := ?OpenFileLimits(none)
	mut start := 0
	for end := 0; end < text.len; end++ {
		if text[end] != `\n` { continue }
		raw_line := unsafe { tos(&u8(text.str) + start, end - start) }
		start = end + 1
		first := after_space(raw_line, 0)
		line := unsafe { tos(&u8(raw_line.str) + first, raw_line.len - first) }
		if !line.starts_with(label) { continue }
		if limits != none { return none }
		soft, after_soft := limit_column(line, label.len)?
		hard, after_hard := limit_column(line, after_soft)?
		unit_start := after_space(line, after_hard)
		if unit_start == after_hard || unit_start + unit.len > line.len { return none }
		tail := unsafe { tos(&u8(line.str) + unit_start, line.len - unit_start) }
		if !tail.starts_with(unit) || after_space(tail, unit.len) != tail.len { return none }
		if !hard.unlimited && (soft.unlimited || soft.value > hard.value) { return none }
		limits = OpenFileLimits{soft: soft, hard: hard}
	}
	return limits
}
