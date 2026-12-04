// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module activityproc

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
	mut at := proc_stat_fields_start(text, pid)?
	mut nice := 0
	mut priority := 0
	mut raw_policy := u64(0)
	mut field := 4
	end := text.len - 1
	for at < end {
		value, next, negative := proc_stat_number(text, at, end)?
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
