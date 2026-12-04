// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import time

const process_cpu_syntax = 'process-cpu-json PID'
const process_cpu_delta_syntax = 'process-cpu-delta-json PID SECONDS'

struct ProcessCpuReport {
	version    int = 1
	pid        int
	user_ns    u64
	system_ns  u64
	elapsed_ms ?u64
}

struct ProcessCpuSample {
	identity u64
	at_ns    u64
	report   ProcessCpuReport
}

fn capture_process_cpu(pid int) !ProcessCpuSample {
	snapshot := capture_process_stat(pid, 'CPU')!
	times := snapshot.accounting.cpu_times or { return error('process CPU time counters are unavailable') }
	return ProcessCpuSample{
		identity: snapshot.identity
		at_ns:    snapshot.at_ns
		report:   ProcessCpuReport{pid: pid, user_ns: times.user_ns, system_ns: times.system_ns}
	}
}

fn read_process_cpu(args []string) !ProcessCpuReport {
	if args.len != 1 { return error('usage: vinix-diagnostics ${process_cpu_syntax}') }
	return capture_process_cpu(positive_id(args[0])!)!.report
}

fn process_cpu_delta(before ProcessCpuSample, after ProcessCpuSample) !ProcessCpuReport {
	if before.identity == 0 || before.identity != after.identity || before.report.pid != after.report.pid {
		return error('process changed between CPU samples')
	}
	if after.at_ns <= before.at_ns || after.at_ns - before.at_ns < u64(time.millisecond) {
		return error('process CPU sampling clock did not advance')
	}
	if after.report.user_ns < before.report.user_ns || after.report.system_ns < before.report.system_ns {
		return error('process CPU time counters went backwards')
	}
	return ProcessCpuReport{
		pid:        after.report.pid
		user_ns:    after.report.user_ns - before.report.user_ns
		system_ns:  after.report.system_ns - before.report.system_ns
		elapsed_ms: (after.at_ns - before.at_ns) / u64(time.millisecond)
	}
}

fn sample_process_cpu(args []string) !ProcessCpuReport {
	pid, seconds := parse_process_counter_interval(args, process_cpu_delta_syntax, 'CPU')!
	before := capture_process_cpu(pid)!
	time.sleep(seconds * time.second)
	after := capture_process_cpu(pid)!
	return process_cpu_delta(before, after)
}
