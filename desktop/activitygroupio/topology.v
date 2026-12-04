// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module activitygroupio

pub struct TopologyLimits {
pub:
	// The cgroup controller represents an unlimited setting with max_u64.
	max_descendants ?u64
	max_depth       ?u64
}

pub struct GroupEvents {
pub:
	frozen    ?bool
	populated ?bool
}

// The cgroup filesystem measures live descendant directories, including empty
// groups, at both the global and cgroup namespace roots.
pub fn descendant_groups(directory int, device u64, buffer &u8) ?u64 {
	data := verified_control_text(directory, c'cgroup.stat', device, buffer, 256)?
	if data.len == 0 || data[data.len - 1] != `\n` { return none }
	return control_number(data, 'nr_descendants ')
}

fn topology_limit(directory int, name &char, device u64, buffer &u8) ?u64 {
	data := verified_control_text(directory, name, device, buffer, 32)?
	if data == 'max\n' { return u64(max_u64) }
	return control_line_number(data, 0)
}

pub fn topology_limits(directory int, device u64, buffer &u8) TopologyLimits {
	return TopologyLimits{
		max_descendants: topology_limit(directory, c'cgroup.max.descendants', device, buffer)
		max_depth: topology_limit(directory, c'cgroup.max.depth', device, buffer)
	}
}

// cgroup.freeze reports the group's own setting.
pub fn local_freeze(directory int, device u64, buffer &u8) ?bool {
	data := verified_control_text(directory, c'cgroup.freeze', device, buffer, 3)?
	return match data {
		'0\n' { false }
		'1\n' { true }
		else { none }
	}
}

fn event_state(data string, field string) ?bool {
	return match control_field(data, field)? {
		'0' { false }
		'1' { true }
		else { none }
	}
}

// Read effective freeze and subtree population from the same verified snapshot.
pub fn group_events(directory int, device u64, buffer &u8) GroupEvents {
	data := verified_control_text(directory, c'cgroup.events', device, buffer, 128) or {
		return GroupEvents{}
	}
	if data.len == 0 || data[data.len - 1] != `\n` { return GroupEvents{} }
	return GroupEvents{
		frozen:    event_state(data, 'frozen ')
		populated: event_state(data, 'populated ')
	}
}

// cgroup.events reports whether the group is frozen locally or by an ancestor.
pub fn effective_freeze(directory int, device u64, buffer &u8) ?bool {
	return group_events(directory, device, buffer).frozen
}

fn controller_list(data string) ?string {
	if data == '\n' { return '' }
	if data.len < 2 || data[data.len - 1] != `\n` { return none }
	mut names := [8]string{}
	mut count := 0
	mut start := 0
	for index in 0 .. data.len {
		ch := data[index]
		if ch == ` ` || index == data.len - 1 {
			if count == names.len || index == start { return none }
			word := unsafe { tos(data.str + start, index - start) }
			for previous in 0 .. count {
				if names[previous] == word { return none }
			}
			names[count] = word
			count++
			start = index + 1
		} else if (ch < `a` || ch > `z`)
			&& (index == start || ((ch < `0` || ch > `9`) && ch != `_`)) {
			return none
		}
	}
	return unsafe { tos(data.str, data.len - 1) }.clone()
}

// The caller owns the returned list of controllers available to the group.
pub fn available_controllers(directory int, device u64, buffer &u8) ?string {
	return controller_list(verified_control_text(directory, c'cgroup.controllers', device, buffer, 128)?)
}

// The caller owns the returned list of controllers enabled for child groups.
pub fn enabled_controllers(directory int, device u64, buffer &u8) ?string {
	return controller_list(verified_control_text(directory, c'cgroup.subtree_control', device, buffer, 128)?)
}

fn cpuset_id(data string, start int) ?(u64, int) {
	mut end := start
	mut id := u64(0)
	for end < data.len && data[end] >= `0` && data[end] <= `9` {
		id = id * 10 + u64(data[end] - `0`)
		if id > max_u32 { return none }
		end++
	}
	if end == start { return none }
	return id, end
}

fn cpuset_list(data string) ?string {
	if data == '\n' { return '' }
	if data.len < 2 || data[data.len - 1] != `\n` { return none }
	mut start := 0
	for {
		first, next := cpuset_id(data, start)?
		mut end := next
		if data[end] == `-` {
			last, after_range := cpuset_id(data, end + 1)?
			if last < first { return none }
			end = after_range
		}
		if end == data.len - 1 { break }
		if data[end] != `,` { return none }
		start = end + 1
	}
	return unsafe { tos(data.str, data.len - 1) }.clone()
}

fn configured_cpuset(directory int, name &char, device u64, buffer &u8, capacity int) ?string {
	data := verified_control_text(directory, name, device, buffer, capacity)?
	// Vinix can return EOF for an unset local selection. Linux returns a blank line.
	if data.len == 0 { return '' }
	return cpuset_list(data)
}

// The caller owns the returned local CPU list. An empty list means inheritance.
pub fn configured_cpus(directory int, device u64, buffer &u8, capacity int) ?string {
	return configured_cpuset(directory, c'cpuset.cpus', device, buffer, capacity)
}

// The caller owns the returned local memory-node list. An empty list means inheritance.
pub fn configured_memory_nodes(directory int, device u64, buffer &u8, capacity int) ?string {
	return configured_cpuset(directory, c'cpuset.mems', device, buffer, capacity)
}

// The caller owns the returned effective CPU ID list.
pub fn effective_cpus(directory int, device u64, buffer &u8, capacity int) ?string {
	return cpuset_list(verified_control_text(directory, c'cpuset.cpus.effective', device, buffer, capacity)?)
}

// The caller owns the returned effective memory-node ID list.
pub fn effective_memory_nodes(directory int, device u64, buffer &u8, capacity int) ?string {
	return cpuset_list(verified_control_text(directory, c'cpuset.mems.effective', device, buffer, capacity)?)
}
