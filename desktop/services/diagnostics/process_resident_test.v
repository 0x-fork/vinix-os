// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.activityproc
import time

fn test_resident_memory_uses_the_proc_stat_rss_field_and_the_running_page_size() ! {
	fixture := '14 (private )\n task) S 1 2 3 0 -1 0 4 0 5 0 3 6 0 0 20 0 2 0 40 0'
	valid := activityproc.parse_process_accounting(fixture + ' 19 0\n', 14) or {
		return error('expected valid process stat')
	}
	assert valid.resident_pages == ?u64(19)
	assert resident_pages_to_bytes(19, 4096)! == 77_824
	assert resident_pages_to_bytes(19, 16_384)! == 311_296
	assert resident_pages_to_bytes(0, 4096)! == 0
	for unavailable in [fixture + '\n', fixture + ' -1\n'] {
		report := activityproc.parse_process_accounting(unavailable, 14) or {
			return error('older CPU and fault reports still use the same stat parser')
		}
		assert report.resident_pages == none
	}
	zero := activityproc.parse_process_accounting(fixture + ' 0\n', 14) or {
		return error('expected zero resident pages')
	}
	assert zero.resident_pages == ?u64(0)
	if _ := resident_pages_to_bytes(max_u64, 4096) { assert false, 'accepted overflow' }
	if _ := resident_pages_to_bytes(19, -1) { assert false, 'accepted an invalid page size' }
}

fn resident_fixture_sample(value u64, at_ms u64) ProcessResidentSample {
	return ProcessResidentSample{
		identity: 27
		at_ns:    at_ms * u64(time.millisecond)
		report:   ProcessResidentReport{pid: 14, resident_bytes: value}
	}
}

fn test_resident_memory_interval_reports_growth_release_and_idle() ! {
	for next in [u64(16_384), 4096, 8192]! {
		delta := process_resident_delta(resident_fixture_sample(8192, 7), resident_fixture_sample(next, 1009))!
		assert delta == ProcessResidentDelta{
			pid:                   14
			resident_bytes_before: 8192
			resident_bytes_after:  next
			resident_bytes_delta:  i64(next) - 8192
			elapsed_ms:            1002
		}
	}
	highest := u64(max_i64) + 1
	lowest := process_resident_delta(resident_fixture_sample(highest, 1), resident_fixture_sample(0, 2))!
	assert lowest.resident_bytes_delta == min_i64
	if _ := process_resident_delta(resident_fixture_sample(0, 1), resident_fixture_sample(highest, 2)) {
		assert false, 'accepted a positive change outside i64'
	}
}

fn test_resident_memory_interval_requires_the_same_process_and_monotonic_clock() {
	before := resident_fixture_sample(4096, 3)
	after := resident_fixture_sample(8192, 7)
	for invalid in [ProcessResidentSample{ ...after, identity: 0 },
		ProcessResidentSample{ ...after, identity: 28 },
		ProcessResidentSample{ ...after, report: ProcessResidentReport{pid: 15, resident_bytes: 8192} },
		ProcessResidentSample{ ...after, at_ns: before.at_ns },
		ProcessResidentSample{ ...after, at_ns: before.at_ns - 1 },
		ProcessResidentSample{ ...after, at_ns: before.at_ns + 1 }] {
		if _ := process_resident_delta(before, invalid) { assert false, 'accepted a discontinuity' }
	}
}
