// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.activityhistory
import os
import time

const system_io_syntax = 'system-io-json SECONDS'
const system_io_limit = 1024

struct SystemIoSample {
	at_ns    u64
	counters [4]u64
}

struct SystemIoReport {
	version                int = 1
	elapsed_ms             u64
	disk_read_bytes        u64
	disk_write_bytes       u64
	network_received_bytes u64
	network_sent_bytes     u64
}

fn parse_system_io(data string) ![4]u64 {
	if data.len == 0 || data.len >= system_io_limit || !data.ends_with('\n') {
		return error('incomplete system I/O counters')
	}
	keys := ['disk_read_bytes:', 'disk_write_bytes:', 'net_recv_bytes:', 'net_send_bytes:']!
	mut counters := [4]u64{}
	mut seen := [4]bool{}
	mut start := 0
	for end, byte in data {
		if byte != `\n` { continue }
		line := unsafe { tos(data.str + start, end - start) }
		start = end + 1
		for index, key in keys {
			if !line.starts_with(key) { continue }
			if seen[index] { return error('duplicate system I/O counter') }
			value, next := activityhistory.number(line, key.len) or {
				return error('invalid system I/O counter')
			}
			if next != line.len { return error('invalid system I/O counter') }
			counters[index] = value
			seen[index] = true
			break
		}
	}
	for present in seen {
		if !present { return error('missing system I/O counter') }
	}
	return counters
}

fn read_system_io() !SystemIoSample {
	mut file := os.open('/proc/activity_io')!
	defer { file.close() }
	mut bytes := [system_io_limit]u8{}
	// The kernel builds a fresh snapshot on each read.
	count := file.read_into_ptr(&bytes[0], bytes.len)!
	at_ns := time.sys_mono_now()
	return SystemIoSample{ at_ns: at_ns, counters: parse_system_io(unsafe { tos(&bytes[0], count) })! }
}

fn system_io_report(before SystemIoSample, after SystemIoSample) !SystemIoReport {
	if after.at_ns <= before.at_ns || after.at_ns - before.at_ns < u64(time.millisecond) {
		return error('system I/O sampling clock did not advance')
	}
	mut bytes := [4]u64{}
	for index, first in before.counters {
		last := after.counters[index]
		if last < first { return error('system I/O counters went backwards') }
		bytes[index] = last - first
	}
	return SystemIoReport{
		elapsed_ms:             (after.at_ns - before.at_ns) / u64(time.millisecond)
		disk_read_bytes:        bytes[0]
		disk_write_bytes:       bytes[1]
		network_received_bytes: bytes[2]
		network_sent_bytes:     bytes[3]
	}
}

fn sample_system_io(args []string) !SystemIoReport {
	if args.len != 1 { return error('usage: vinix-diagnostics ${system_io_syntax}') }
	seconds := decimal(args[0]) or { return error('system I/O sampling duration must be 1 to 10 seconds') }
	if seconds < 1 || seconds > 10 {
		return error('system I/O sampling duration must be 1 to 10 seconds')
	}
	before := read_system_io()!
	time.sleep(seconds * time.second)
	after := read_system_io()!
	return system_io_report(before, after)
}
