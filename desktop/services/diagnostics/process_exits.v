// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.processexits

struct RetainedProcessExit {
	pid                    i32
	accounting_id          string
	uptime_ms              u64
	exit_code              ?int
	signal                 ?int
	cpu_ns                 u64
	gpu_ns                 ?u64
	peak_rss_bytes         u64
	network_received_bytes u64
	network_sent_bytes     u64
	event_wakeups          u64
}

struct ProcessExitReport {
	version int = 1
	exits   []RetainedProcessExit
}

fn process_exit_reading(record processexits.Record) ?RetainedProcessExit {
	status := process_exit_status(record)?
	return RetainedProcessExit{
		pid:                    record.pid
		accounting_id:          record.accounting_id.str()
		uptime_ms:              record.at_ns / 1_000_000
		exit_code:              if status.signal == 0 { ?int(status.exit_code) } else { none }
		signal:                 if status.signal != 0 { ?int(status.signal) } else { none }
		cpu_ns:                 record.cpu_ns
		gpu_ns:                 if record.gpu_ns == max_u64 { none } else { ?u64(record.gpu_ns) }
		peak_rss_bytes:         record.peak_rss_bytes
		network_received_bytes: record.received_bytes
		network_sent_bytes:     record.sent_bytes
		event_wakeups:          record.wakeups
	}
}

fn read_process_exits(args []string) !ProcessExitReport {
	if args.len != 0 { return error('usage: vinix-diagnostics process-exits-json') }
	mut table := processexits.Table{}
	defer { clear_task_bytes(unsafe { &u8(&table) }, u32(sizeof(processexits.Table))) }
	if !table.read() { return error('cannot read the retained process exit table') }
	mut exits := []RetainedProcessExit{cap: table.len()}
	for index in 0 .. table.len() {
		if reading := process_exit_reading(table.at(index)) { exits << reading }
	}
	return ProcessExitReport{exits: exits}
}

fn (report ProcessExitReport) release() {
	for reading in report.exits {
		release_task_bytes(reading.accounting_id.str, u32(reading.accounting_id.len))
	}
	unsafe { report.exits.free() }
}
