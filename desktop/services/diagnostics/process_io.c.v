// SPDX-License-Identifier: GPL-2.0-or-later
module main

import desktop.activityhistory
import time

const process_io_syntax = 'process-io-json PID'
const process_io_delta_syntax = 'process-io-delta-json PID SECONDS'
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
	elapsed_ms             ?u64
}

struct ProcessIoSample {
	identity u64
	at_ns    u64
	report   ProcessIoReport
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
	return process_io_report(pid, values)
}

fn process_io_report(pid int, values [8]?u64) !ProcessIoReport {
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

fn (report ProcessIoReport) counters() [8]?u64 {
	return [?u64(report.logical_read_bytes), ?u64(report.logical_write_bytes), ?u64(report.disk_read_bytes),
		?u64(report.disk_write_bytes), report.network_received_bytes, report.network_sent_bytes,
		report.event_wakeups, report.idle_dispatches]!
}

fn process_io_identity(pid int, status TaskStatus) !u64 {
	if status.pid != pid || status.tid != pid || status.state == 'zombie' || status.accounting_id == 0 {
		return error('live process identity is unavailable')
	}
	return status.accounting_id
}

fn read_process_io(args []string) !ProcessIoReport {
	if args.len != 1 { return error('usage: vinix-diagnostics ${process_io_syntax}') }
	sample := capture_process_io(positive_id(args[0])!)!
	return sample.report
}

fn capture_process_io(pid int) !ProcessIoSample {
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
	at_ns := time.sys_mono_now()
	after := process_io_identity(pid, task_status(status_path)!)!
	if before != after { return error('process changed during I/O inspection') }
	return ProcessIoSample{
		identity: before
		at_ns:    at_ns
		report:   parse_process_io(pid, unsafe { tos(&data[0], count) })!
	}
}

fn process_io_delta(before ProcessIoSample, after ProcessIoSample) !ProcessIoReport {
	if before.identity == 0 || before.identity != after.identity || before.report.pid != after.report.pid {
		return error('process changed between I/O samples')
	}
	if after.at_ns <= before.at_ns || after.at_ns - before.at_ns < u64(time.millisecond) {
		return error('process I/O sampling clock did not advance')
	}
	previous := before.report.counters()
	current := after.report.counters()
	mut changes := [8]?u64{}
	for index in 0 .. changes.len {
		old := previous[index] or { continue }
		new := current[index] or { continue }
		if new < old { return error('process I/O counters went backwards') }
		changes[index] = new - old
	}
	report := process_io_report(before.report.pid, changes)!
	return ProcessIoReport{ ...report, elapsed_ms: (after.at_ns - before.at_ns) / u64(time.millisecond) }
}

fn parse_process_io_interval(args []string) !(int, int) {
	if args.len != 2 { return error('usage: vinix-diagnostics ${process_io_delta_syntax}') }
	pid := positive_id(args[0])!
	seconds := decimal(args[1]) or { return error('process I/O sampling duration must be 1 to 10 seconds') }
	if seconds < 1 || seconds > 10 {
		return error('process I/O sampling duration must be 1 to 10 seconds')
	}
	return pid, seconds
}

fn sample_process_io(args []string) !ProcessIoReport {
	pid, seconds := parse_process_io_interval(args)!
	before := capture_process_io(pid)!
	time.sleep(seconds * time.second)
	after := capture_process_io(pid)!
	return process_io_delta(before, after)
}
