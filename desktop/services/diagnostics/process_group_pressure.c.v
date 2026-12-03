// SPDX-License-Identifier: GPL-2.0-or-later
module main

import desktop.activitygroupio
import time

#include <poll.h>

struct C.pollfd {
mut:
	fd      int
	events  i16
	revents i16
}

fn C.poll(&C.pollfd, uint, int) int

const group_pressure_syntax = 'wait-process-group-pressure PID SECONDS'
const group_pressure_observe_syntax = 'observe-process-group-pressure PID SECONDS MAX_UPDATES'
const group_pressure_filter_syntax = 'observe-process-group-pressure-for PID SECONDS MAX_UPDATES memory|swap|cpu|io|tasks'
const group_pressure_export_syntax = 'export-process-group-pressure PID SECONDS MAX_UPDATES'
const max_group_pressure_updates = 32

enum GroupPressureResource {
	all
	memory
	swap
	cpu
	io
	tasks
}

struct GroupPressureReport {
	version   int = 1
	pid       int
	cgroup    string
	status    string
	waited_ms u64
	initial   activitygroupio.PressureNotice
	update    ?activitygroupio.PressureNotice
}

struct GroupPressureUpdate {
	elapsed_ms u64
	snapshot   activitygroupio.PressureNotice
}

struct GroupPressureObservation {
	version    int = 1
	pid        int
	cgroup     string
	resource   ?GroupPressureResource
	status     string
	elapsed_ms u64
	initial    activitygroupio.PressureNotice
	updates    []GroupPressureUpdate
}

struct GroupPressureCounts {
	version        int = 1
	status         string
	update_count   int
mut:
	memory_updates int
	swap_updates   int
	cpu_updates    int
	io_updates     int
	task_updates   int
}

fn (observation &GroupPressureObservation) release() {
	release_task_bytes(observation.cgroup.str, u32(observation.cgroup.len))
	unsafe { observation.updates.free() }
}

fn parse_group_pressure_args(args []string) !(int, int) {
	if args.len != 2 { return error('usage: vinix-diagnostics ${group_pressure_syntax}') }
	pid := positive_id(args[0])!
	seconds := decimal(args[1]) or { return error('group pressure wait must be 1 to 30 seconds') }
	if seconds < 1 || seconds > 30 { return error('group pressure wait must be 1 to 30 seconds') }
	return pid, seconds
}

fn parse_group_pressure_observation_args(args []string, syntax string) !(int, int, int) {
	if args.len != 3 { return error('usage: vinix-diagnostics ${syntax}') }
	pid, seconds := parse_group_pressure_args(args[..2])!
	updates := decimal(args[2]) or {
		return error('group pressure update limit must be 1 to ${max_group_pressure_updates}')
	}
	if updates < 1 || updates > max_group_pressure_updates {
		return error('group pressure update limit must be 1 to ${max_group_pressure_updates}')
	}
	return pid, seconds, updates
}

fn parse_group_pressure_resource(name string) !GroupPressureResource {
	return match name {
		'memory' { .memory }
		'swap' { .swap }
		'cpu' { .cpu }
		'io' { .io }
		'tasks' { .tasks }
		else { return error('group pressure resource must be memory, swap, cpu, io or tasks') }
	}
}

fn (resource GroupPressureResource) changed(previous activitygroupio.PressureNotice,
	current activitygroupio.PressureNotice) bool {
	// The pressure parser requires both summaries.
	before := previous.pressure.summary or { return false }
	after := current.pressure.summary or { return false }
	return match resource {
		.all { true }
		.memory { before.memory != after.memory || previous.pressure.memory != current.pressure.memory }
		.swap { previous.pressure.swap_limit_events != current.pressure.swap_limit_events }
		.cpu { before.cpu_throttles != after.cpu_throttles }
		.io { before.io_throttles != after.io_throttles }
		.tasks { previous.task_limit != current.task_limit || previous.task_denials != current.task_denials }
	}
}

fn read_group_pressure(fd int) !activitygroupio.PressureNotice {
	mut data := [768]u8{}
	length := C.diagnostics_pread(fd, &data[0], data.len, 0)
	if length <= 0 || length >= data.len {
		return error('incomplete process group pressure snapshot')
	}
	return activitygroupio.parse_pressure_notice(unsafe { tos(&data[0], length) }) or {
		return error('invalid process group pressure snapshot')
	}
}

fn poll_group_pressure(fd int, started u64, deadline u64) !bool {
	pressure_events := i16(C.POLLIN | C.POLLPRI)
	mut pending := C.pollfd{ fd: fd, events: pressure_events }
	for {
		now := time.sys_mono_now()
		if now < started { return error('process group pressure clock went backwards') }
		if now >= deadline { return false }
		remaining_ms := (deadline - now + u64(time.millisecond) - 1) / u64(time.millisecond)
		count := C.poll(&pending, 1, int(remaining_ms))
		if count == 0 { return false }
		if count < 0 && C.errno == C.EINTR { continue }
		if count < 0 || pending.revents & i16(C.POLLERR | C.POLLHUP | C.POLLNVAL) != 0
			|| pending.revents & pressure_events == 0 {
			return error('cannot wait for process group pressure')
		}
		return true
	}
	return false
}

fn verify_group_pressure_target(pid int, identity u64, binding ProcessGroupBinding) ! {
	ending := read_group_binding(pid, identity)!
	defer { release_task_bytes(ending.path.str, u32(ending.path.len)) }
	after := capture_process_io(pid)!
	if binding != ending || identity != after.identity {
		return error('process changed cgroup while waiting for pressure')
	}
}

fn collect_group_pressure(pid int, seconds int, limit int, resource GroupPressureResource) !GroupPressureObservation {
	process := capture_process_io(pid)!
	binding := read_group_binding(pid, process.identity)!
	defer { release_task_bytes(binding.path.str, u32(binding.path.len)) }
	bound := find_bound_group_directory(binding)!
	defer { C.close(bound.fd) }
	fd := activitygroupio.open_pressure_control(bound.fd, binding.device) or {
		return error('verified process group pressure control is unavailable')
	}
	defer { C.close(fd) }
	initial := read_group_pressure(fd)!
	started := time.sys_mono_now()
	deadline := started + u64(seconds) * u64(time.second)
	if deadline <= started { return error('process group pressure wait overflowed') }
	mut updates := []GroupPressureUpdate{cap: limit}
	mut complete := false
	defer { if !complete { unsafe { updates.free() } } }
	mut previous := initial
	mut previous_time := started
	for updates.len < limit {
		if !poll_group_pressure(fd, started, deadline)! { break }
		notice := read_group_pressure(fd)!
		if notice.generation <= previous.generation {
			return error('process group pressure generation did not advance')
		}
		now := time.sys_mono_now()
		if now < previous_time { return error('process group pressure clock went backwards') }
		if resource.changed(previous, notice) {
			updates << GroupPressureUpdate{
				elapsed_ms: (now - started) / u64(time.millisecond)
				snapshot:   notice
			}
		}
		previous = notice
		previous_time = now
		if updates.len < limit { verify_group_pressure_target(pid, process.identity, binding)! }
	}
	finished := time.sys_mono_now()
	if finished < previous_time { return error('process group pressure clock went backwards') }
	verify_group_pressure_target(pid, process.identity, binding)!
	complete = true
	return GroupPressureObservation{
		pid:        pid
		cgroup:     binding.path.clone()
		resource:   if resource == .all { none } else { ?GroupPressureResource(resource) }
		status:     if updates.len == limit { 'limit' } else { 'timeout' }
		elapsed_ms: (finished - started) / u64(time.millisecond)
		initial:    initial
		updates:    updates
	}
}

fn wait_process_group_pressure(args []string) !GroupPressureReport {
	pid, seconds := parse_group_pressure_args(args)!
	observation := collect_group_pressure(pid, seconds, 1, .all)!
	defer { unsafe { observation.updates.free() } }
	ready := observation.updates.len != 0
	return GroupPressureReport{
		pid:       pid
		cgroup:    observation.cgroup
		status:    if ready { 'changed' } else { 'timeout' }
		waited_ms: observation.elapsed_ms
		initial:   observation.initial
		update:    if ready { ?activitygroupio.PressureNotice(observation.updates[0].snapshot) } else { none }
	}
}

fn observe_process_group_pressure(args []string, filtered bool) !GroupPressureObservation {
	mut operands := args
	resource := if filtered {
		if args.len != 4 { return error('usage: vinix-diagnostics ${group_pressure_filter_syntax}') }
		operands = args[..3]
		parse_group_pressure_resource(args[3])!
	} else {
		GroupPressureResource.all
	}
	pid, seconds, limit := parse_group_pressure_observation_args(operands, group_pressure_observe_syntax)!
	return collect_group_pressure(pid, seconds, limit, resource)
}

// Use the same transitions as the resource filters. One update can match
// multiple resources, even when several kernel changes coalesce into it.
fn (observation &GroupPressureObservation) counts() GroupPressureCounts {
	mut counts := GroupPressureCounts{
		status:       observation.status
		update_count: observation.updates.len
	}
	mut previous := observation.initial
	for update in observation.updates {
		current := update.snapshot
		if GroupPressureResource.memory.changed(previous, current) { counts.memory_updates++ }
		if GroupPressureResource.swap.changed(previous, current) { counts.swap_updates++ }
		if GroupPressureResource.cpu.changed(previous, current) { counts.cpu_updates++ }
		if GroupPressureResource.io.changed(previous, current) { counts.io_updates++ }
		if GroupPressureResource.tasks.changed(previous, current) { counts.task_updates++ }
		previous = current
	}
	return counts
}

fn export_process_group_pressure(args []string) !GroupPressureCounts {
	pid, seconds, limit := parse_group_pressure_observation_args(args, group_pressure_export_syntax)!
	observation := collect_group_pressure(pid, seconds, limit, .all)!
	defer { observation.release() }
	return observation.counts()
}
