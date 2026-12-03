// SPDX-License-Identifier: GPL-2.0-or-later
module activityproc

import desktop.activityhistory

const proc_status_read_limit = 65_536

pub enum SeccompMode {
	disabled
	strict
	filter
}

pub struct ProcessSecurity {
pub:
	no_new_privileges ?bool
	seccomp_mode      ?SeccompMode
	filter_count      ?u64
}

pub struct ProcessStatus {
pub:
	accounting_id ?u64
	security      ProcessSecurity
}

fn status_number(line string, start int) ?u64 {
	first := after_space(line, start)
	value, end := activityhistory.number(line, first)?
	if (line[first] == `0` && end - first > 1) || after_space(line, end) != line.len {
		return none
	}
	return value
}

// All fields come from one complete procfs read. Malformed or repeated rows
// invalidate only that field. The positive accounting ID binds the sample.
pub fn process_status(text string) ProcessStatus {
	if text.len == 0 || text.len >= proc_status_read_limit || text[text.len - 1] != `\n` {
		return ProcessStatus{}
	}
	keys := ['VinixAccountingId:', 'NoNewPrivs:', 'Seccomp:', 'Seccomp_filters:']!
	mut values := [4]?u64{}
	mut seen := [4]bool{}
	mut start := 0
	for end := 0; end < text.len; end++ {
		if text[end] != `\n` { continue }
		line := unsafe { tos(&u8(text.str) + start, end - start) }
		start = end + 1
		for index, key in keys {
			if !line.starts_with(key) { continue }
			values[index] = if seen[index] { none } else { status_number(line, key.len) }
			seen[index] = true
			break
		}
	}
	id := values[0] or { u64(0) }
	no_new := values[1] or { u64(2) }
	mode := match values[2] or { u64(3) } {
		0 { ?SeccompMode(.disabled) }
		1 { ?SeccompMode(.strict) }
		2 { ?SeccompMode(.filter) }
		else { none }
	}
	return ProcessStatus{
		accounting_id: if id != 0 { id } else { none }
		security: ProcessSecurity{
			no_new_privileges: if no_new <= 1 { no_new == 1 } else { none }
			seccomp_mode: mode
			filter_count: values[3]
		}
	}
}
