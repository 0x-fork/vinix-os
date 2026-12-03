// SPDX-License-Identifier: GPL-2.0-or-later
module activityproc

import desktop.activityhistory

const proc_scheduling_read_limit = 1024

pub enum SchedulingPolicy {
	normal
	fifo
	round_robin
	batch
	idle
	deadline
}

pub fn (policy SchedulingPolicy) linux_name() string {
	return match policy {
		.normal { 'SCHED_OTHER' }
		.fifo { 'SCHED_FIFO' }
		.round_robin { 'SCHED_RR' }
		.batch { 'SCHED_BATCH' }
		.idle { 'SCHED_IDLE' }
		.deadline { 'SCHED_DEADLINE' }
	}
}

pub struct LeaderScheduling {
pub:
	policy            SchedulingPolicy
	nice              int
	realtime_priority int
}

pub fn parse_leader_scheduling(text string, pid int) ?LeaderScheduling {
	if pid <= 0 || text.len == 0 || text.len >= proc_scheduling_read_limit || text[text.len - 1] != `\n` {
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
	mut at := end_command + 4
	mut nice := 0
	mut priority := 0
	mut raw_policy := u64(0)
	mut field := 4
	end := text.len - 1
	for at < end {
		negative := text[at] == `-`
		start := if negative { at + 1 } else { at }
		if start >= end || text[start] < `0` || text[start] > `9` { return none }
		value, next := activityhistory.number(text, start)?
		if next != end && text[next] != ` ` { return none }
		match field {
			19 {
				if (negative && (value == 0 || value > 20)) || (!negative && value > 19) { return none }
				nice = if negative { -int(value) } else { int(value) }
			}
			40 {
				if negative || value > 99 { return none }
				priority = int(value)
			}
			41 {
				if negative { return none }
				raw_policy = value
			}
			else {}
		}
		field++
		at = next + 1
	}
	if field <= 41 || at != end + 1 { return none }
	policy := match raw_policy {
		0 { SchedulingPolicy.normal }
		1 { SchedulingPolicy.fifo }
		2 { SchedulingPolicy.round_robin }
		3 { SchedulingPolicy.batch }
		5 { SchedulingPolicy.idle }
		6 { SchedulingPolicy.deadline }
		else { return none }
	}
	if (priority > 0) != (policy == .fifo || policy == .round_robin) { return none }
	return LeaderScheduling{policy: policy, nice: nice, realtime_priority: priority}
}
