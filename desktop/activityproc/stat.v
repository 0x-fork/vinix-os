// SPDX-License-Identifier: GPL-2.0-or-later
module activityproc

import desktop.activityhistory

const proc_stat_read_limit = 1024

fn proc_stat_fields_start(text string, pid int) ?int {
	if pid <= 0 || text.len == 0 || text.len >= proc_stat_read_limit || text[text.len - 1] != `\n` {
		return none
	}
	shown_pid, command := activityhistory.number(text, 0)?
	if shown_pid != u64(pid) || text[0] == ` ` || text[0] == `\t` || text[0] == `0`
		|| command + 2 >= text.len || text[command] != ` ` || text[command + 1] != `(` {
		return none
	}
	// The command may contain closing parentheses and newlines. The final
	// delimiter precedes a single state byte and the numbered fields.
	end_command := text.last_index(') ') or { return none }
	if end_command < command + 2 || end_command + 4 >= text.len
		|| text[end_command + 2] !in [`R`, `S`, `D`, `T`, `t`, `I`, `P`, `W`]!
		|| text[end_command + 3] != ` ` {
		return none
	}
	return end_command + 4
}

fn proc_stat_number(text string, at int, end int) ?(u64, int, bool) {
	negative := text[at] == `-`
	start := if negative { at + 1 } else { at }
	if start >= end || text[start] < `0` || text[start] > `9` { return none }
	value, next := activityhistory.number(text, start)?
	if next != end && text[next] != ` ` { return none }
	return value, next, negative
}

pub struct ProcessPageFaults {
pub:
	minor u64
	major u64
}

pub fn parse_process_page_faults(text string, pid int) ?ProcessPageFaults {
	mut at := proc_stat_fields_start(text, pid)?
	mut minor := u64(0)
	mut major := u64(0)
	mut field := 4
	end := text.len - 1
	for at < end {
		value, next, negative := proc_stat_number(text, at, end)?
		// Fault counters in fields 11 and 13 belong to reaped children.
		if field in [10, 11, 12, 13]! && negative { return none }
		match field {
			10 { minor = value }
			12 { major = value }
			else {}
		}
		field++
		at = next + 1
	}
	if field <= 13 || at != end + 1 { return none }
	return ProcessPageFaults{minor: minor, major: major}
}
