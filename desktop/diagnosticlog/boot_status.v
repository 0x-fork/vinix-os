// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module diagnosticlog

pub enum BootProbeState {
	no_probe_records
	started
	deadline_exceeded
	probe_unavailable
	ready
}

pub struct BootStatus {
pub:
	version int = 1
pub mut:
	state              BootProbeState
	start_retained     bool
	elapsed_seconds    ?int
	deadline_misses    int
	unavailable_checks int
}

pub struct BootStatusComparison {
pub:
	version                     int = 1
	before                      BootStatus
	after                       BootStatus
	ready_elapsed_delta_seconds ?i64
}

struct BootStatusRows {
mut:
	status   [2]BootStatus
	retained [2]bool
}

fn (mut status BootStatus) record(entry Event) {
	if entry.pid != 0 {
		return
	}
	if entry.kind == .boot_started && entry.component == 'init' && entry.value == 0 {
		status = BootStatus{
			state:          .started
			start_retained: true
		}
		return
	}
	if entry.component != 'desktop' || status.state == .ready {
		return
	}
	match entry.kind {
		.desktop_ready {
			status.state = .ready
		}
		.desktop_timeout {
			status.state = .deadline_exceeded
			status.deadline_misses++
		}
		.desktop_probe_unavailable {
			status.state = .probe_unavailable
			status.unavailable_checks++
		}
		else {
			return
		}
	}
	status.elapsed_seconds = entry.value
}

// Interpret the retained desktop boot probe records from one journal snapshot.
// For the previous boot, boot_id is the live ID used by the retained selector.
pub fn (j Journal) boot_status(boot_id string, previous bool) !BootStatus {
	if !valid_boot_id(boot_id) {
		return error('diagnostics boot-status requires a canonical lowercase boot UUID')
	}
	options := if previous {
		ScanOptions{ previous_to_boot_id: boot_id }
	} else {
		ScanOptions{ boot_id: boot_id }
	}
	files := j.files()!
	defer {
		files[0].close()
		files[1].close()
	}
	selected := options.resolve_retained_boot(files)!
	defer {
		if previous {
			unsafe { selected.boot_id.free() }
		}
	}
	rows := read_boot_status_snapshot(files, selected.boot_id, '')!
	return rows.status[0]
}

fn read_boot_status_snapshot(files [2]File, before_id string, after_id string) !BootStatusRows {
	filter := ScanOptions{boot_id: if after_id == '' { before_id } else { '' }}
	mut rows := BootStatusRows{status: [BootStatus{}, BootStatus{}]!}
	for file in files {
		if file.size == 0 {
			continue
		}
		buffer := read_file_buffer(file, 0)!
		mut records := &RecordCursor{ buffer: buffer }
		defer {
			unsafe {
				free(records)
				buffer.free()
			}
		}
		for {
			entry := records.next(filter) or { break }
			if entry.boot_id == before_id {
				rows.retained[0] = true
				rows.status[0].record(entry)
			} else if after_id != '' && entry.boot_id == after_id {
				rows.retained[1] = true
				rows.status[1].record(entry)
			}
			entry.release_decoded()
		}
	}
	return rows
}

// Both requested boots must have a retained journal row, even when neither
// has a retained desktop probe. An empty before selector uses the same
// capped snapshot to find the most recent earlier boot.
fn compare_boot_status_snapshot(files [2]File, requested_before_id string, after_id string) !BootStatusComparison {
	before_id := if requested_before_id == '' {
		previous_boot_in_snapshot(files, after_id)!
	} else {
		requested_before_id
	}
	defer { if requested_before_id == '' { unsafe { before_id.free() } } }
	rows := read_boot_status_snapshot(files, before_id, after_id)!
	if !rows.retained[0] { return error('before boot is not retained in this diagnostics journal') }
	if !rows.retained[1] { return error('after boot is not retained in this diagnostics journal') }
	before := rows.status[0]
	after := rows.status[1]
	return BootStatusComparison{
		before: before
		after:  after
		ready_elapsed_delta_seconds: ready_elapsed_delta(before, after)
	}
}

fn ready_elapsed_delta(before BootStatus, after BootStatus) ?i64 {
	if before.state != .ready || after.state != .ready { return none }
	first := before.elapsed_seconds?
	last := after.elapsed_seconds?
	if first < 0 || last < 0 { return none }
	return i64(last) - i64(first)
}

fn (j Journal) compare_retained_boot_status(before_id string, after_id string) !BootStatusComparison {
	files := j.files()!
	defer {
		files[0].close()
		files[1].close()
	}
	return compare_boot_status_snapshot(files, before_id, after_id)
}

pub fn (j Journal) compare_boot_status(before_id string, after_id string) !BootStatusComparison {
	validate_boot_pair(before_id, after_id, 'compare-boot-status')!
	return j.compare_retained_boot_status(before_id, after_id)
}

pub fn (j Journal) compare_current_previous_boot_status(current_id string) !BootStatusComparison {
	if !valid_boot_id(current_id) {
		return error('diagnostics compare-boot-status requires a canonical lowercase current boot UUID')
	}
	return j.compare_retained_boot_status('', current_id)
}
