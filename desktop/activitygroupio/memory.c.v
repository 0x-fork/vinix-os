// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module activitygroupio

import desktop.activityhistory

pub enum MemoryPressure {
	normal
	warning
	critical
}

pub struct PressureSummary {
pub:
	memory       MemoryPressure
	cpu_throttles u64
	io_throttles  u64
}

pub struct PressureSnapshot {
pub:
	memory_bytes      ?u64
	memory_peak_bytes ?u64
	memory            MemoryControls
	swap_limit_events ?u64
	summary           ?PressureSummary
}

pub struct PressureNotice {
pub:
	generation    u64
	pressure      PressureSnapshot
	swap_bytes    ?u64
	tasks         ?u64
	task_limit    ?u64
	task_denials  ?u64
}

pub struct MemoryControls {
pub:
	// The controller uses max_u64 for an unlimited threshold or limit.
	high_bytes   ?u64
	max_bytes    ?u64
	high_events  ?u64
	max_events   ?u64
}

pub struct MemoryBreakdown {
pub:
	anonymous_bytes ?u64
	kernel_bytes    ?u64
}

pub struct MemoryOomEvents {
pub:
	events       ?u64
	kill_targets ?u64
}

pub enum MemoryOomPolicy {
	largest_process
	whole_group
}

pub struct SwapSnapshot {
pub:
	bytes     ?u64
	max_bytes ?u64
}

fn control_line_number(data string, start int) ?u64 {
	if data.len < start + 2 || data[start] < `0` || data[start] > `9` { return none }
	value, end := activityhistory.number(data, start)?
	if end != data.len - 1 || data[end] != `\n` { return none }
	return value
}

fn control_field(data string, prefix string) ?string {
	mut field := ?string(none)
	mut start := 0
	for end, byte in data {
		if byte != `\n` { continue }
		line := unsafe { tos(data.str + start, end - start) }
		start = end + 1
		if !line.starts_with(prefix) { continue }
		if field != none || line.len == prefix.len { return none }
		field = unsafe { tos(line.str + prefix.len, line.len - prefix.len) }
	}
	return field
}

fn control_number(data string, prefix string) ?u64 {
	field := control_field(data, prefix)?
	if field[0] < `0` || field[0] > `9` { return none }
	value, end := activityhistory.number(field, 0)?
	if end != field.len { return none }
	return value
}

fn pressure_summary(data string) ?PressureSummary {
	level := control_field(data, 'level ')?
	memory := match level {
		'normal' { MemoryPressure.normal }
		'warning' { MemoryPressure.warning }
		'critical' { MemoryPressure.critical }
		else { return none }
	}
	return PressureSummary{
		memory: memory
		cpu_throttles: control_number(data, 'cpu_throttled_events ')?
		io_throttles: control_number(data, 'io_throttled_events ')?
	}
}

// Use one maintenance snapshot for charged memory, its controls and pressure.
// Reading memory.current would walk process page tables on every refresh.
pub fn pressure_snapshot(directory int, device u64, buffer &u8) ?PressureSnapshot {
	data := verified_control_text(directory, c'resource.pressure', device, buffer, 768)?
	return parse_pressure_snapshot(data)
}

fn parse_pressure_snapshot(data string) ?PressureSnapshot {
	if data.len == 0 || data[data.len - 1] != `\n` { return none }
	return PressureSnapshot{
		memory_bytes: control_number(data, 'memory_current ')
		memory_peak_bytes: control_number(data, 'memory_peak ')
		memory: MemoryControls{
			high_bytes: control_number(data, 'memory_high ')
			max_bytes: control_number(data, 'memory_max ')
			high_events: control_number(data, 'memory_high_events ')
			max_events: control_number(data, 'memory_max_events ')
		}
		swap_limit_events: control_number(data, 'swap_max_events ')
		summary: pressure_summary(data)
	}
}

// Keep the same verified open description while acknowledging and waiting
// for successive generations of the kernel pressure snapshot.
pub fn open_pressure_control(directory int, device u64) ?int {
	return open_verified_control(directory, c'resource.pressure', device)
}

pub fn parse_pressure_notice(data string) ?PressureNotice {
	pressure := parse_pressure_snapshot(data)?
	generation := control_number(data, 'generation ')?
	if generation == 0 || pressure.summary == none { return none }
	return PressureNotice{
		generation:   generation
		pressure:     pressure
		swap_bytes:   control_number(data, 'swap_current ')
		tasks:        control_number(data, 'pids_current ')
		task_limit:   control_number(data, 'pids_max ')
		task_denials: control_number(data, 'pids_max_events ')
	}
}

pub fn charged_memory_bytes(directory int, device u64, buffer &u8) ?u64 {
	snapshot := pressure_snapshot(directory, device, buffer)?
	return snapshot.memory_bytes
}

// memory.stat refreshes the group's process and page-map accounting.
pub fn memory_breakdown(directory int, device u64, buffer &u8) MemoryBreakdown {
	data := verified_control_text(directory, c'memory.stat', device, buffer, 256) or {
		return MemoryBreakdown{}
	}
	if data.len == 0 || data[data.len - 1] != `\n` { return MemoryBreakdown{} }
	return MemoryBreakdown{
		anonymous_bytes: control_number(data, 'anon ')
		kernel_bytes: control_number(data, 'kernel ')
	}
}

// Recheck the control before displaying a previously verified sample.
pub fn memory_breakdown_available(directory int, device u64) bool {
	fd := open_verified_control(directory, c'memory.stat', device) or { return false }
	C.close(fd)
	return true
}

pub fn memory_oom_events(directory int, device u64, buffer &u8) MemoryOomEvents {
	// The global cgroup root has no memory.events file.
	data := verified_control_text(directory, c'memory.events', device, buffer, 256) or {
		return MemoryOomEvents{}
	}
	return parse_memory_oom_events(data)
}

fn parse_memory_oom_events(data string) MemoryOomEvents {
	if data.len == 0 || data[data.len - 1] != `\n` { return MemoryOomEvents{} }
	return MemoryOomEvents{
		events: control_number(data, 'oom ')
		kill_targets: control_number(data, 'oom_kill ')
	}
}

pub fn memory_oom_policy(directory int, device u64, buffer &u8) ?MemoryOomPolicy {
	// The global cgroup root has no per-group OOM policy.
	data := verified_control_text(directory, c'memory.oom.group', device, buffer, 3)?
	return match data {
		'0\n' { MemoryOomPolicy.largest_process }
		'1\n' { MemoryOomPolicy.whole_group }
		else { none }
	}
}

pub fn swap_snapshot(directory int, device u64, root_path bool, buffer &u8) SwapSnapshot {
	maximum := verified_control_text(directory, c'memory.swap.max', device, buffer, 32)
	if root_path && maximum == none {
		// The global root has no swap limit and obtaining its usage walks
		// process page tables. A real group at a namespace root has both.
		return SwapSnapshot{}
	}
	limit := if data := maximum {
		if data == 'max\n' { ?u64(max_u64) } else { control_line_number(data, 0) }
	} else {
		none
	}
	bytes := if data := verified_control_text(directory, c'memory.swap.current', device, buffer, 32) {
		control_line_number(data, 0)
	} else {
		none
	}
	return SwapSnapshot{bytes: bytes, max_bytes: limit}
}
