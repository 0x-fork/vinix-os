// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import json2
import time

fn test_page_fault_reports_preserve_zero_and_measure_the_actual_interval() ! {
	before := ProcessPageFaultSample{
		identity: 8
		at_ns:    u64(time.second)
		report:   ProcessPageFaultReport{pid: 42, minor_faults: max_u64 - 2}
	}
	after := ProcessPageFaultSample{
		...before
		at_ns:  before.at_ns + u64(1250 * time.millisecond)
		report: ProcessPageFaultReport{pid: 42, minor_faults: max_u64, major_faults: 0}
	}
	assert json2.encode(after.report) == '{"version":1,"pid":42,"minor_faults":18446744073709551615,"major_faults":0}'
	assert json2.encode(process_page_fault_delta(before, after)!) == '{"version":1,"pid":42,"minor_faults":2,"major_faults":0,"elapsed_ms":1250}'
}

fn test_page_fault_delta_refuses_changed_identity_decreasing_counts_and_bad_clocks() {
	before := ProcessPageFaultSample{
		identity: 8
		at_ns:    u64(2 * time.second)
		report:   ProcessPageFaultReport{pid: 42, minor_faults: 8, major_faults: 3}
	}
	after := ProcessPageFaultSample{...before, at_ns: before.at_ns + u64(time.second)}
	for invalid in [
		ProcessPageFaultSample{...after, identity: 9},
		ProcessPageFaultSample{...after, report: ProcessPageFaultReport{...after.report, pid: 43}},
		ProcessPageFaultSample{...after, report: ProcessPageFaultReport{...after.report, minor_faults: 7}},
		ProcessPageFaultSample{...after, report: ProcessPageFaultReport{...after.report, major_faults: 2}},
		ProcessPageFaultSample{...after, at_ns: before.at_ns - 1},
		ProcessPageFaultSample{...after, at_ns: before.at_ns + 1},
	] {
		if _ := process_page_fault_delta(before, invalid) {
			assert false, 'accepted mismatched or decreasing page-fault samples'
		}
	}
}
