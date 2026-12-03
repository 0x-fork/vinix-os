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

struct GroupPressureReport {
	version   int = 1
	pid       int
	cgroup    string
	status    string
	waited_ms u64
	initial   activitygroupio.PressureNotice
	update    ?activitygroupio.PressureNotice
}

fn parse_group_pressure_args(args []string) !(int, int) {
	if args.len != 2 { return error('usage: vinix-diagnostics ${group_pressure_syntax}') }
	pid := positive_id(args[0])!
	seconds := decimal(args[1]) or { return error('group pressure wait must be 1 to 30 seconds') }
	if seconds < 1 || seconds > 30 { return error('group pressure wait must be 1 to 30 seconds') }
	return pid, seconds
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

fn poll_group_pressure(fd int, started u64, seconds int) !bool {
	deadline := started + u64(seconds) * u64(time.second)
	if deadline <= started { return error('process group pressure wait overflowed') }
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

fn wait_process_group_pressure(args []string) !GroupPressureReport {
	pid, seconds := parse_group_pressure_args(args)!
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
	ready := poll_group_pressure(fd, started, seconds)!
	update := if ready {
		notice := read_group_pressure(fd)!
		if notice.generation <= initial.generation {
			return error('process group pressure generation did not advance')
		}
		?activitygroupio.PressureNotice(notice)
	} else {
		none
	}
	finished := time.sys_mono_now()
	if finished < started { return error('process group pressure clock went backwards') }
	ending := read_group_binding(pid, process.identity)!
	defer { release_task_bytes(ending.path.str, u32(ending.path.len)) }
	after := capture_process_io(pid)!
	if binding != ending || process.identity != after.identity {
		return error('process changed cgroup while waiting for pressure')
	}
	return GroupPressureReport{
		pid:       pid
		cgroup:    binding.path.clone()
		status:    if ready { 'changed' } else { 'timeout' }
		waited_ms: (finished - started) / u64(time.millisecond)
		initial:   initial
		update:    update
	}
}
