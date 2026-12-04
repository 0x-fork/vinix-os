// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.processexits

const process_exit_export_usage = 'export-process-exits${uptime_options}'

struct ProcessExitTotals {
	version int = 1
mut:
	successful_exits       int
	nonzero_exits          int
	signal_deaths          int
	cpu_ns                 u64
	gpu_samples            int
	gpu_ns                 ?u64
	max_peak_rss_bytes     u64
	network_received_bytes u64
	network_sent_bytes     u64
	event_wakeups          u64
}

fn add_exit_counter(total u64, value u64) !u64 {
	if value > max_u64 - total { return error('retained process exit totals exceed 64 bits') }
	return total + value
}

fn (mut totals ProcessExitTotals) include(record processexits.Record, window UptimeWindow) ! {
	if !window.includes(record.at_ns) { return }
	status := process_exit_status(record) or { return }
	gpu_available := record.gpu_ns != max_u64
	gpu_ns := if gpu_available {
		?u64(add_exit_counter(totals.gpu_ns or { u64(0) }, record.gpu_ns)!)
	} else {
		totals.gpu_ns
	}
	totals = ProcessExitTotals{
		...totals
		cpu_ns:                 add_exit_counter(totals.cpu_ns, record.cpu_ns)!
		gpu_ns:                 gpu_ns
		max_peak_rss_bytes:     if record.peak_rss_bytes > totals.max_peak_rss_bytes {
			record.peak_rss_bytes
		} else {
			totals.max_peak_rss_bytes
		}
		network_received_bytes: add_exit_counter(totals.network_received_bytes, record.received_bytes)!
		network_sent_bytes:     add_exit_counter(totals.network_sent_bytes, record.sent_bytes)!
		event_wakeups:          add_exit_counter(totals.event_wakeups, record.wakeups)!
	}
	if gpu_available { totals.gpu_samples++ }
	if status.signal != 0 {
		totals.signal_deaths++
	} else if status.exit_code != 0 {
		totals.nonzero_exits++
	} else {
		totals.successful_exits++
	}
}

fn export_process_exits(args []string) !ProcessExitTotals {
	window := export_uptime(args, process_exit_export_usage)!
	mut table := processexits.Table{}
	defer { clear_task_bytes(unsafe { &u8(&table) }, u32(sizeof(processexits.Table))) }
	if !table.read() { return error('cannot read the retained process exit table') }
	mut totals := ProcessExitTotals{}
	for index in 0 .. table.len() { totals.include(table.at(index), window)! }
	return totals
}
