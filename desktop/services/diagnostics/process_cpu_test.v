// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import json2
import time

fn test_process_cpu_reports_preserve_zero_and_measure_split_interval() ! {
	before := ProcessCpuSample{
		identity: 8
		at_ns:    u64(time.second)
		report:   ProcessCpuReport{pid: 42, user_ns: 40_000_000, system_ns: 0}
	}
	after := ProcessCpuSample{
		...before
		at_ns:  before.at_ns + u64(1250 * time.millisecond)
		report: ProcessCpuReport{pid: 42, user_ns: 90_000_000, system_ns: 0}
	}
	assert json2.encode(before.report) == '{"version":1,"pid":42,"user_ns":40000000,"system_ns":0}'
	assert json2.encode(process_cpu_delta(before, after)!) == '{"version":1,"pid":42,"user_ns":50000000,"system_ns":0,"elapsed_ms":1250}'
}

fn test_process_cpu_refuses_changed_identity_decreasing_counts_and_bad_clocks() {
	before := ProcessCpuSample{
		identity: 8
		at_ns:    u64(2 * time.second)
		report:   ProcessCpuReport{pid: 42, user_ns: 40_000_000, system_ns: 30_000_000}
	}
	after := ProcessCpuSample{...before, at_ns: before.at_ns + u64(time.second)}
	for invalid in [
		ProcessCpuSample{...after, identity: 9},
		ProcessCpuSample{...after, report: ProcessCpuReport{...after.report, pid: 43}},
		ProcessCpuSample{...after, report: ProcessCpuReport{...after.report, user_ns: 30_000_000}},
		ProcessCpuSample{...after, report: ProcessCpuReport{...after.report, system_ns: 20_000_000}},
		ProcessCpuSample{...after, at_ns: before.at_ns - 1},
		ProcessCpuSample{...after, at_ns: before.at_ns + 1},
	] {
		if _ := process_cpu_delta(before, invalid) {
			assert false, 'accepted mismatched or decreasing process CPU samples'
		}
	}
}
