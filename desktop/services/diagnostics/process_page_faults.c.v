// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import time

const process_page_faults_syntax = 'process-page-faults-json PID'
const process_page_faults_delta_syntax = 'process-page-faults-delta-json PID SECONDS'

struct ProcessPageFaultReport {
	version      int = 1
	pid          int
	minor_faults u64
	major_faults u64
	elapsed_ms   ?u64
}

struct ProcessPageFaultSample {
	identity u64
	at_ns    u64
	report   ProcessPageFaultReport
}

fn capture_process_page_faults(pid int) !ProcessPageFaultSample {
	snapshot := capture_process_stat(pid, 'page-fault')!
	return ProcessPageFaultSample{
		identity: snapshot.identity
		at_ns:    snapshot.at_ns
		report:   ProcessPageFaultReport{
			pid:          pid
			minor_faults: snapshot.accounting.page_faults.minor
			major_faults: snapshot.accounting.page_faults.major
		}
	}
}

fn read_process_page_faults(args []string) !ProcessPageFaultReport {
	if args.len != 1 { return error('usage: vinix-diagnostics ${process_page_faults_syntax}') }
	return capture_process_page_faults(positive_id(args[0])!)!.report
}

fn process_page_fault_delta(before ProcessPageFaultSample, after ProcessPageFaultSample) !ProcessPageFaultReport {
	if before.identity == 0 || before.identity != after.identity || before.report.pid != after.report.pid {
		return error('process changed between page-fault samples')
	}
	if after.at_ns <= before.at_ns || after.at_ns - before.at_ns < u64(time.millisecond) {
		return error('process page-fault sampling clock did not advance')
	}
	if after.report.minor_faults < before.report.minor_faults || after.report.major_faults < before.report.major_faults {
		return error('process page-fault counters went backwards')
	}
	return ProcessPageFaultReport{
		pid:          after.report.pid
		minor_faults: after.report.minor_faults - before.report.minor_faults
		major_faults: after.report.major_faults - before.report.major_faults
		elapsed_ms:   (after.at_ns - before.at_ns) / u64(time.millisecond)
	}
}

fn sample_process_page_faults(args []string) !ProcessPageFaultReport {
	pid, seconds := parse_process_counter_interval(args, process_page_faults_delta_syntax, 'page-fault')!
	before := capture_process_page_faults(pid)!
	time.sleep(seconds * time.second)
	after := capture_process_page_faults(pid)!
	return process_page_fault_delta(before, after)
}
