// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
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

pub struct ProcessCpuTimes {
pub:
	user_ns   u64
	system_ns u64
}

// A thread running throughout the interval accounts for 100 percent.
pub fn (current ProcessCpuTimes) utilization_since(previous ProcessCpuTimes, elapsed_ns u64) (?f64, ?f64) {
	return cpu_time_percent(current.user_ns, previous.user_ns, elapsed_ns),
		cpu_time_percent(current.system_ns, previous.system_ns, elapsed_ns)
}

fn cpu_time_percent(current_ns u64, previous_ns u64, elapsed_ns u64) ?f64 {
	if elapsed_ns == 0 || current_ns < previous_ns { return none }
	return f64(current_ns - previous_ns) * 100.0 / f64(elapsed_ns)
}

pub struct ProcessAccounting {
pub:
	page_faults    ProcessPageFaults
	cpu_times      ?ProcessCpuTimes
	resident_pages ?u64
}

// Vinix exports process stat CPU time at USER_HZ=100.
const process_cpu_tick_ns = u64(10_000_000)

fn process_cpu_time_ns(ticks u64, negative bool) ?u64 {
	if negative || ticks > max_u64 / process_cpu_tick_ns { return none }
	return ticks * process_cpu_tick_ns
}

pub fn parse_process_accounting(text string, pid int) ?ProcessAccounting {
	mut at := proc_stat_fields_start(text, pid)?
	mut minor := u64(0)
	mut major := u64(0)
	mut user_ns := ?u64(none)
	mut system_ns := ?u64(none)
	mut resident_pages := ?u64(none)
	mut field := 4
	end := text.len - 1
	for at < end {
		value, next, negative := proc_stat_number(text, at, end)?
		// Fault counters in fields 11 and 13 belong to reaped children.
		if field in [10, 11, 12, 13]! && negative { return none }
		match field {
			10 { minor = value }
			12 { major = value }
			14 { user_ns = process_cpu_time_ns(value, negative) }
			15 { system_ns = process_cpu_time_ns(value, negative) }
			24 { if !negative { resident_pages = value } }
			else {}
		}
		field++
		at = next + 1
	}
	if field <= 13 || at != end + 1 { return none }
	mut cpu_times := ?ProcessCpuTimes(none)
	if user := user_ns {
		if system := system_ns { cpu_times = ProcessCpuTimes{user_ns: user, system_ns: system} }
	}
	return ProcessAccounting{
		page_faults:    ProcessPageFaults{minor: minor, major: major}
		cpu_times:      cpu_times
		resident_pages: resident_pages
	}
}

pub fn parse_process_page_faults(text string, pid int) ?ProcessPageFaults {
	return parse_process_accounting(text, pid)?.page_faults
}
