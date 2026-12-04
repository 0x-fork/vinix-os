// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.processexits
import json2

struct ObservedExitCounters {
	pid                    i32 @[required]
	accounting_id          string @[required]
	uptime_ms              u64 @[required]
	exit_code              ?int
	signal                 ?int
	cpu_ns                 u64 @[required]
	gpu_ns                 ?u64
	peak_rss_bytes         u64 @[required]
	network_received_bytes u64 @[required]
	network_sent_bytes     u64 @[required]
	event_wakeups          u64 @[required]
}

struct ObservedExitCountersReport {
	version int @[required]
	exits   []ObservedExitCounters @[required]
}

struct ObservedExitTotals {
	version int @[required]
mut:
	successful_exits       int @[required]
	nonzero_exits          int @[required]
	signal_deaths          int @[required]
	cpu_ns                 u64 @[required]
	gpu_samples            int @[required]
	gpu_ns                 ?u64
	max_peak_rss_bytes     u64 @[required]
	network_received_bytes u64 @[required]
	network_sent_bytes     u64 @[required]
	event_wakeups          u64 @[required]
}

fn check_exit_totals(executable string, args []string, from_ms u64, to_ms u64) !ObservedExitTotals {
	mut kernel := processexits.Table{}
	if !kernel.read() { return error('cannot read fixture exit table for totals') }
	mut expected := ObservedExitTotals{
		version: 1
		successful_exits: 0
		nonzero_exits: 0
		signal_deaths: 0
		cpu_ns: 0
		gpu_samples: 0
		max_peak_rss_bytes: 0
		network_received_bytes: 0
		network_sent_bytes: 0
		event_wakeups: 0
	}
	for index in 0 .. kernel.len() {
		entry := kernel.at(index)
		uptime := entry.at_ns / 1_000_000
		if uptime < from_ms || uptime > to_ms { continue }
		if entry.status & 0x7f != 0 {
			expected.signal_deaths++
		} else if entry.status == 0 {
			expected.successful_exits++
		} else {
			expected.nonzero_exits++
		}
		expected.cpu_ns += entry.cpu_ns
		if entry.gpu_ns != max_u64 {
			expected.gpu_samples++
			expected.gpu_ns = (expected.gpu_ns or { u64(0) }) + entry.gpu_ns
		}
		if entry.peak_rss_bytes > expected.max_peak_rss_bytes { expected.max_peak_rss_bytes = entry.peak_rss_bytes }
		expected.network_received_bytes += entry.received_bytes
		expected.network_sent_bytes += entry.sent_bytes
		expected.event_wakeups += entry.wakeups
	}
	result := run(executable, args)
	if result.exit_code != 0 { return error('cannot export exit totals: ${result.output}') }
	view := json2.decode[ObservedExitTotals](result.output, strict: true)!
	if view != expected { return error('exit totals differ from the caller kernel snapshot: ${result.output}') }
	return view
}

fn check_exit_counters(executable string, args []string, required []int, hidden []int) !ObservedExitCountersReport {
	mut kernel := processexits.Table{}
	if !kernel.read() { return error('cannot read fixture exit table') }
	result := run(executable, args)
	if result.exit_code != 0 { return error('cannot collect exit counters: ${result.output}') }
	view := json2.decode[ObservedExitCountersReport](result.output, strict: true)!
	if view.version != 1 || view.exits.len < required.len || view.exits.len > 256 {
		return error('invalid exit report v${view.version} with ${view.exits.len} rows, expected at least ${required.len}')
	}
	mut next := 0
	for entry in view.exits {
		if entry.pid in hidden { return error('exit report leaked an ineligible process') }
		if entry.pid !in required { continue }
		if next == required.len || entry.pid != required[next] {
			return error('exit report did not preserve the kernel order')
		}
		raw := kernel.find(entry.accounting_id.u64()) or {
			return error('exit report identity missing from kernel table')
		}
		expected_gpu := if raw.gpu_ns == max_u64 { none } else { ?u64(raw.gpu_ns) }
		if entry.pid != raw.pid || entry.accounting_id != raw.accounting_id.str()
			|| entry.uptime_ms != raw.at_ns / 1_000_000 || entry.cpu_ns != raw.cpu_ns
			|| entry.gpu_ns != expected_gpu || entry.peak_rss_bytes != raw.peak_rss_bytes
			|| entry.network_received_bytes != raw.received_bytes || entry.network_sent_bytes != raw.sent_bytes
			|| entry.event_wakeups != raw.wakeups {
			return error('exit metrics did not match the retained kernel record')
		}
		signal := int(raw.status & 0x7f)
		if signal == 0 {
			if entry.exit_code != ?int(raw.status >> 8) || entry.signal != none {
				return error('exit report omitted the process exit code')
			}
		} else if entry.signal != ?int(signal) || entry.exit_code != none {
			return error('exit report omitted the process signal')
		}
		next++
	}
	if next != required.len { return error('missing eligible fixture exit') }
	return view
}

fn check_ordinary_exit_counters(foreign int) ! {
	if C.setgid(1000) != 0 || C.setuid(1000) != 0 || C.geteuid() != 1000
		|| C.prctl(C.PR_SET_DUMPABLE, 1, 0, 0, 0) != 0 {
		return error('cannot switch to the ordinary fixture user')
	}
	worker := C.fork()
	if worker == 0 {
		system_io_network_transfer() or {
			report(err.msg())
			C._exit(2)
			return
		}
		C._exit(0)
		return
	}
	mut status := 0
	if worker <= 0 || C.waitpid(worker, &status, 0) != worker || status != 0 {
		return error('ordinary loopback worker failed')
	}
	C.usleep(20_000)
	private := reaped_exit(0, false)!
	failed := reaped_exit(7, true)!
	signaled := reaped_signal()!
	view := check_exit_counters('/usr/bin/vinix-admin', ['diagnostics', 'process-exits-json'],
		[signaled, failed, worker], [foreign, private])!
	for entry in view.exits {
		if entry.pid != worker { continue }
		if entry.exit_code != ?int(0) || entry.network_received_bytes != system_io_udp_bytes
			|| entry.network_sent_bytes != system_io_udp_bytes {
			return error('successful exit lost the worker loopback traffic')
		}
		bound := entry.uptime_ms.str()
		totals := check_exit_totals(program, ['export-process-exits', '--uptime-from-ms', bound,
			'--uptime-to-ms', bound], entry.uptime_ms, entry.uptime_ms)!
		if totals.successful_exits != 1 || totals.nonzero_exits != 0 || totals.signal_deaths != 0
			|| totals.network_received_bytes != system_io_udp_bytes || totals.network_sent_bytes != system_io_udp_bytes {
			return error('inclusive exit export did not isolate the worker')
		}
	}
	check_exit_totals('/usr/bin/vinix-admin', ['diagnostics', 'export-process-exits'], 0, max_u64)!
}

fn test_process_exit_report_guest() ! {
	foreign := reaped_exit(13, true)!
	check_exit_totals(program, ['export-process-exits'], 0, max_u64)!
	check_exit_counters(program, ['process-exits-json'], [foreign], [])!
	for invalid in [run(program, ['process-exits-json', '/tmp/exits']),
		run('/usr/bin/vinix-admin', ['diagnostics', 'process-exits-json', '--system'])] {
		if invalid.exit_code == 0 || !invalid.output.contains('usage:') || invalid.output.contains('"exits"') {
			return error('exit report accepted a path or scope override')
		}
	}
	if !run('/usr/bin/vinix-admin', ['help', 'diagnostics']).output.contains('diagnostics process-exits-json')
		|| !run(program, ['--help']).output.contains('vinix-diagnostics process-exits-json') {
		return error('exit report is missing from command help')
	}
	if !run('/usr/bin/vinix-admin', ['help', 'diagnostics']).output.contains('diagnostics export-process-exits')
		|| !run(program, ['--help']).output.contains('vinix-diagnostics export-process-exits') {
		return error('exit export is missing from command help')
	}
	for invalid in [run(program, ['export-process-exits', '/tmp/exits', '0']),
		run('/usr/bin/vinix-admin', ['diagnostics', 'export-process-exits', '--system'])] {
		if invalid.exit_code == 0 || !invalid.output.contains('usage:') || invalid.output.contains('"gpu_samples"') {
			return error('exit export accepted a path or scope override')
		}
	}
	child := C.fork()
	if child == 0 {
		check_ordinary_exit_counters(foreign) or {
			report(err.msg())
			C._exit(1)
			return
		}
		C._exit(0)
		return
	}
	mut status := 0
	if child <= 0 || C.waitpid(child, &status, 0) != child || status != 0 {
		return error('ordinary exit counters checks failed')
	}
	report('HWTEST PROCESS EXIT REPORT PASS successful and failed exits, kernel counters, loopback, and caller isolation')
	report('HWTEST PROCESS EXIT TOTALS PASS aggregate counters, caller scope, and an inclusive uptime window')
}
