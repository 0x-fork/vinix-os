// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.activitygroupio
import desktop.activityhistory
import encoding.utf8
import time

#include <sys/stat.h>

fn C.fstat(int, &C.stat) int

const process_group_syntax = 'process-group-json PID'
const group_path_limit = 4096
const group_mount_limit = 64 * 1024

struct ProcessGroupBinding {
	device u64
	inode  u64
	path   string
}

struct GroupProcessCounts {
	direct  u64
	subtree u64
}

struct BoundGroupDirectory {
	fd        int
	processes GroupProcessCounts
}

struct GroupPressureEvents {
	memory_high   ?u64
	memory_max    ?u64
	swap_max      ?u64
	cpu_throttles ?u64
	io_throttles  ?u64
}

fn (events GroupPressureEvents) when_available() ?GroupPressureEvents {
	if events.memory_high == none && events.memory_max == none && events.swap_max == none
		&& events.cpu_throttles == none && events.io_throttles == none {
		return none
	}
	return events
}

fn group_pressure_events(pressure activitygroupio.PressureSnapshot) ?GroupPressureEvents {
	summary := pressure.summary
	return GroupPressureEvents{
		memory_high:   pressure.memory.high_events
		memory_max:    pressure.memory.max_events
		swap_max:      pressure.swap_limit_events
		cpu_throttles: if value := summary { ?u64(value.cpu_throttles) } else { none }
		io_throttles:  if value := summary { ?u64(value.io_throttles) } else { none }
	}.when_available()
}

struct ProcessGroupReport {
	version           int = 1
	pid               int
	cgroup            string
	processes         GroupProcessCounts
	cpu               activitygroupio.CpuTimes
	cpu_limit         ?activitygroupio.CpuLimit
	tasks             activitygroupio.TaskSnapshot
	memory_bytes      ?u64
	memory_peak_bytes ?u64
	disk              ?activitygroupio.DiskIo
	pressure_events   ?GroupPressureEvents
}

struct ProcessGroupSample {
	process_identity u64
	device           u64
	inode            u64
	at_ns            u64
	report           ProcessGroupReport
}

fn absolute_group_path(path string) bool {
	if path == '/' { return true }
	if path.len < 2 || path[0] != `/` || !utf8.validate_str(path) { return false }
	mut start := 1
	for end in 1 .. path.len + 1 {
		if end < path.len && path[end] != `/` {
			if path[end] < 0x20 || path[end] == 0x7f { return false }
			continue
		}
		name := unsafe { tos(path.str + start, end - start) }
		if name in ['', '.', '..'] { return false }
		start = end + 1
	}
	return true
}

fn parse_group_binding(data string, accounting_id u64) ?ProcessGroupBinding {
	first := data.index_u8(`\n`)
	if first < 1 || data.len < first + 6 || !data.ends_with('\n') { return none }
	line := unsafe { tos(data.str, first) }
	id, start_device := activityhistory.number(line, 0)?
	device, start_inode := activityhistory.number(line, start_device)?
	inode, end := activityhistory.number(line, start_inode)?
	if id == 0 || id != accounting_id || device == 0 || inode == 0 || end != first { return none }
	if unsafe { tos(data.str + first + 1, 3) } != '0::' { return none }
	path := unsafe { tos(data.str + first + 4, data.len - first - 5) }
	if !absolute_group_path(path) { return none }
	return ProcessGroupBinding{device, inode, path.clone()}
}

fn read_group_binding(pid int, accounting_id u64) !ProcessGroupBinding {
	path := '/proc/${pid}/cgroup_identity'
	defer { unsafe { path.free() } }
	fd := open_task_file(path, 'cgroup identity')!
	defer { C.close(fd) }
	mut data := [group_path_limit]u8{}
	count := C.diagnostics_pread(fd, &data[0], data.len, 0)
	if count < 0 { return task_read_error('cgroup identity', C.errno) }
	if count == 0 || count == data.len {
		return error('task cgroup identity is unavailable or oversized')
	}
	return parse_group_binding(unsafe { tos(&data[0], count) }, accounting_id) or {
		return error('task cgroup identity could not be verified')
	}
}

fn parse_group_counts(data string) ?GroupProcessCounts {
	if !data.starts_with('direct ') { return none }
	direct, next := activityhistory.number(data, 7)?
	if next + 10 >= data.len || unsafe { tos(data.str + next, 9) } != '\nsubtree ' { return none }
	subtree, end := activityhistory.number(data, next + 9)?
	if subtree < direct || end != data.len - 1 || data[end] != `\n` { return none }
	return GroupProcessCounts{direct, subtree}
}

fn decode_group_mount_path(field string) ?string {
	if field.len >= group_path_limit { return none }
	mut buffer := [group_path_limit]u8{}
	mut length := 0
	for start := 0; start < field.len; start++ {
		mut byte := field[start]
		if byte == `\\` {
			if start + 3 >= field.len { return none }
			byte = match unsafe { tos(field.str + start + 1, 3) } {
				'040' { ` ` }
				'134' { `\\` }
				else { return none }
			}
			start += 3
		}
		buffer[length] = byte
		length++
	}
	path := unsafe { tos(&buffer[0], length) }
	if !absolute_group_path(path) { return none }
	return path.clone()
}

fn group_mount_point(line string) ?string {
	separator := line.index(' - cgroup2 ')?
	mut start := 0
	for _ in 0 .. 4 {
		for start < separator && line[start] != ` ` { start++ }
		if start == separator { return none }
		start++
	}
	mut end := start
	for end < separator && line[end] != ` ` { end++ }
	if end >= separator { return none }
	return decode_group_mount_path(unsafe { tos(line.str + start, end - start) })
}

fn open_bound_group_directory(path string, binding ProcessGroupBinding) ?BoundGroupDirectory {
	directory := activitygroupio.open_directory(path)
	if directory < 0 { return none }
	mut opened := false
	defer { if !opened { C.close(directory) } }
	fd := activitygroupio.open_control(directory, c'cgroup.vinix.processes')
	if fd < 0 { return none }
	defer { C.close(fd) }
	mut info := C.stat{}
	if C.fstat(fd, unsafe { &info }) != 0 || u64(info.st_dev) != binding.device || u64(info.st_ino) != binding.inode
		|| info.st_mode & C.S_IFMT != C.S_IFREG {
		return none
	}
	mut data := [64]u8{}
	length := C.diagnostics_pread(fd, &data[0], data.len, 0)
	if length <= 0 || length >= data.len { return none }
	processes := parse_group_counts(unsafe { tos(&data[0], length) })?
	opened = true
	return BoundGroupDirectory{directory, processes}
}

fn sample_process_group(pid int, binding ProcessGroupBinding) !ProcessGroupReport {
	bound := find_bound_group_directory(binding)!
	directory := bound.fd
	defer { C.close(directory) }
	mut data := [group_path_limit]u8{}
	is_root := binding.path == '/'
	pressure := activitygroupio.pressure_snapshot(directory, binding.device, &data[0]) or {
		activitygroupio.PressureSnapshot{}
	}
	return ProcessGroupReport{
		pid:               pid
		cgroup:            binding.path
		processes:         bound.processes
		cpu:               activitygroupio.cpu_times(directory, binding.device, is_root, &data[0])
		cpu_limit:         activitygroupio.cpu_limit(directory, binding.device, &data[0])
		tasks:             activitygroupio.task_snapshot(directory, binding.device, is_root, &data[0])
		memory_bytes:      pressure.memory_bytes
		memory_peak_bytes: pressure.memory_peak_bytes
		disk:              activitygroupio.disk_io(directory, binding.device, is_root, &data[0], data.len)
		pressure_events:   group_pressure_events(pressure)
	}
}

fn find_bound_group_directory(binding ProcessGroupBinding) !BoundGroupDirectory {
	mut inventory := [group_mount_limit]u8{}
	length := read_proc_snapshot('/proc/self/mountinfo', &inventory[0], inventory.len)!
	if length == 0 || inventory[length - 1] != `\n` {
		return error('cgroup mount inventory is incomplete')
	}
	mut start := 0
	for end in 0 .. length {
		if inventory[end] != `\n` { continue }
		line := unsafe { tos(&inventory[start], end - start) }
		start = end + 1
		mount := group_mount_point(line) or { continue }
		defer { unsafe { mount.free() } }
		if binding.path != '/' && mount != '/' {
			candidate := mount + binding.path
			defer { unsafe { candidate.free() } }
			if bound := open_bound_group_directory(candidate, binding) { return bound }
		} else {
			candidate := if binding.path == '/' { mount } else { binding.path }
			if bound := open_bound_group_directory(candidate, binding) { return bound }
		}
		// A visible bind mount can expose the exact group under a new name.
		if binding.path != '/' && mount != '/' {
			if bound := open_bound_group_directory(mount, binding) { return bound }
		}
	}
	return error('no visible cgroup mount matched the process group identity')
}

fn read_process_group(args []string) !ProcessGroupReport {
	if args.len != 1 { return error('usage: vinix-diagnostics ${process_group_syntax}') }
	return capture_process_group(positive_id(args[0])!)!.report
}

fn capture_process_group(pid int) !ProcessGroupSample {
	before := capture_process_io(pid)!
	binding := read_group_binding(pid, before.identity)!
	defer { unsafe { binding.path.free() } }
	report := sample_process_group(pid, binding)!
	at_ns := time.sys_mono_now()
	verify_group_target(pid, before.identity, binding, 'during inspection')!
	return ProcessGroupSample{
		process_identity: before.identity
		device:           binding.device
		inode:            binding.inode
		at_ns:            at_ns
		report:           ProcessGroupReport{ ...report, cgroup: binding.path.clone() }
	}
}

fn verify_group_target(pid int, identity u64, binding ProcessGroupBinding, operation string) ! {
	ending := read_group_binding(pid, identity)!
	defer { release_task_bytes(ending.path.str, u32(ending.path.len)) }
	after := capture_process_io(pid)!
	if binding != ending || identity != after.identity {
		return error('process changed cgroup ${operation}')
	}
}
