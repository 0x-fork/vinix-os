// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import os
import time

const process_resident_syntax = 'process-resident-json PID'
const process_resident_delta_syntax = 'process-resident-delta-json PID SECONDS'

struct ProcessResidentReport {
	version        int = 1
	pid            int
	resident_bytes u64
}

struct ProcessResidentSample {
	identity u64
	at_ns    u64
	report   ProcessResidentReport
}

struct ProcessResidentDelta {
	version               int = 1
	pid                   int
	resident_bytes_before u64
	resident_bytes_after  u64
	resident_bytes_delta  i64
	elapsed_ms            u64
}

fn resident_pages_to_bytes(pages u64, page_size int) !u64 {
	if page_size <= 0 || pages > max_u64 / u64(page_size) {
		return error('invalid process resident memory page count or size')
	}
	return pages * u64(page_size)
}

fn capture_process_resident(pid int) !ProcessResidentSample {
	snapshot := capture_process_stat(pid, 'resident memory')!
	pages := snapshot.accounting.resident_pages or {
		return error('process resident memory is unavailable')
	}
	return ProcessResidentSample{
		identity: snapshot.identity
		at_ns:    snapshot.at_ns
		report:   ProcessResidentReport{pid: pid, resident_bytes: resident_pages_to_bytes(pages, os.page_size())!}
	}
}

fn read_process_resident(args []string) !ProcessResidentReport {
	if args.len != 1 { return error('usage: vinix-diagnostics ${process_resident_syntax}') }
	return capture_process_resident(positive_id(args[0])!)!.report
}

fn process_resident_delta(before ProcessResidentSample, after ProcessResidentSample) !ProcessResidentDelta {
	if before.identity == 0 || before.identity != after.identity || before.report.pid != after.report.pid {
		return error('process changed between resident memory samples')
	}
	if after.at_ns <= before.at_ns || after.at_ns - before.at_ns < u64(time.millisecond) {
		return error('process resident memory sampling clock did not advance')
	}
	old := before.report.resident_bytes
	new := after.report.resident_bytes
	growing := new >= old
	magnitude := if growing { new - old } else { old - new }
	limit := if growing { u64(max_i64) } else { u64(max_i64) + 1 }
	if magnitude > limit { return error('process resident memory change exceeds the report range') }
	// Subtract one before casting so a decrease of 2^63 also fits in i64.
	change := if growing { i64(magnitude) } else { -i64(magnitude - 1) - 1 }
	return ProcessResidentDelta{
		pid:                   after.report.pid
		resident_bytes_before: old
		resident_bytes_after:  new
		resident_bytes_delta:  change
		elapsed_ms:            (after.at_ns - before.at_ns) / u64(time.millisecond)
	}
}

fn sample_process_resident(args []string) !ProcessResidentDelta {
	pid, seconds := parse_process_counter_interval(args, process_resident_delta_syntax, 'resident memory')!
	before := capture_process_resident(pid)!
	time.sleep(seconds * time.second)
	after := capture_process_resident(pid)!
	return process_resident_delta(before, after)
}
