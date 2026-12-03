// SPDX-License-Identifier: GPL-2.0-or-later
module main

import desktop.activityhistory

const process_io_syntax = 'process-io-json PID'
const process_io_limit = 2048

struct ProcessIoReport {
	version                int = 1
	pid                    int
	logical_read_bytes     u64
	logical_write_bytes    u64
	disk_read_bytes        u64
	disk_write_bytes       u64
	network_received_bytes ?u64
	network_sent_bytes     ?u64
	event_wakeups          ?u64
	idle_dispatches        ?u64
}

fn parse_process_io(pid int, data string) !ProcessIoReport {
	if data.len == 0 || data.len >= process_io_limit || !data.ends_with('\n') {
		return error('incomplete process I/O counters')
	}
	keys := ['rchar:', 'wchar:', 'read_bytes:', 'write_bytes:', 'net_recv_bytes:', 'net_send_bytes:',
		'event_wakeups:', 'idle_dispatches:']!
	mut values := [8]?u64{}
	mut start := 0
	for end, byte in data {
		if byte != `\n` { continue }
		line := unsafe { tos(data.str + start, end - start) }
		start = end + 1
		for index, key in keys {
			if !line.starts_with(key) { continue }
			if values[index] != none { return error('duplicate process I/O counter') }
			value, next := activityhistory.number(line, key.len) or {
				return error('invalid process I/O counter')
			}
			if next != line.len { return error('invalid process I/O counter') }
			values[index] = value
			break
		}
	}
	return ProcessIoReport{
		pid:                    pid
		logical_read_bytes:     values[0] or { return error('logical read count is unavailable') }
		logical_write_bytes:    values[1] or { return error('logical write count is unavailable') }
		disk_read_bytes:        values[2] or { return error('disk read count is unavailable') }
		disk_write_bytes:       values[3] or { return error('disk write count is unavailable') }
		network_received_bytes: values[4]
		network_sent_bytes:     values[5]
		event_wakeups:          values[6]
		idle_dispatches:        values[7]
	}
}

fn process_io_identity(pid int, status TaskStatus) !u64 {
	if status.pid != pid || status.tid != pid || status.state == 'zombie' || status.accounting_id == 0 {
		return error('live process identity is unavailable')
	}
	return status.accounting_id
}

fn read_process_io(args []string) !ProcessIoReport {
	if args.len != 1 { return error('usage: vinix-diagnostics ${process_io_syntax}') }
	pid := positive_id(args[0])!
	status_path := '/proc/${pid}/status'
	io_path := '/proc/${pid}/io'
	defer {
		unsafe {
			status_path.free()
			io_path.free()
		}
	}
	before := process_io_identity(pid, task_status(status_path)!)!
	fd := open_task_file(io_path, 'I/O counters')!
	defer { C.close(fd) }
	mut data := [process_io_limit]u8{}
	defer { clear_task_bytes(&data[0], uint(data.len)) }
	count := C.diagnostics_pread(fd, &data[0], data.len, 0)
	if count < 0 { return task_read_error('I/O counters', C.errno) }
	after := process_io_identity(pid, task_status(status_path)!)!
	if before != after { return error('process changed during I/O inspection') }
	return parse_process_io(pid, unsafe { tos(&data[0], count) })
}
