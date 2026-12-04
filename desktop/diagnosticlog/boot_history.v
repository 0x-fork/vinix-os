// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module diagnosticlog

pub const max_boot_status_history = 32

pub struct BootStatusEntry {
pub:
	boot_id string
pub mut:
	status BootStatus
}

pub struct BootStatusHistory {
pub:
	version int = 1
pub mut:
	boots []BootStatusEntry
}

pub struct BootStatusCounts {
pub:
	version int = 1
	boots   int
pub mut:
	no_probe_records   int
	started            int
	deadline_exceeded  int
	probe_unavailable  int
	ready              int
	deadline_misses    int
	unavailable_checks int
}

pub fn (history &BootStatusHistory) counts() BootStatusCounts {
	mut counts := BootStatusCounts{boots: history.boots.len}
	for boot in history.boots {
		match boot.status.state {
			.no_probe_records { counts.no_probe_records++ }
			.started { counts.started++ }
			.deadline_exceeded { counts.deadline_exceeded++ }
			.probe_unavailable { counts.probe_unavailable++ }
			.ready { counts.ready++ }
		}
		counts.deadline_misses += boot.status.deadline_misses
		counts.unavailable_checks += boot.status.unavailable_checks
	}
	return counts
}

pub fn (history &BootStatusHistory) release() {
	unsafe {
		for boot in history.boots {
			boot.boot_id.free()
		}
		history.boots.free()
	}
}

fn (history &BootStatusHistory) index_of(boot_id string) int {
	for index, boot in history.boots {
		if boot.boot_id == boot_id {
			return index
		}
	}
	return -1
}

fn (mut history BootStatusHistory) select_recent(files [2]File, limit int) ! {
	for index := files.len - 1; index >= 0; index-- {
		if files[index].size == 0 {
			continue
		}
		buffer := read_file_buffer(files[index], 0)!
		mut records := &RecordCursor{buffer: buffer, offset: buffer.len}
		defer {
			unsafe {
				free(records)
				buffer.free()
			}
		}
		for history.boots.len < limit {
			entry := records.previous(ScanOptions{}) or { break }
			if entry.boot_id != '' && history.index_of(entry.boot_id) == -1 {
				history.boots << BootStatusEntry{boot_id: entry.boot_id.clone()}
			}
			entry.release_decoded()
		}
		if history.boots.len == limit {
			return
		}
	}
}

fn (mut history BootStatusHistory) read_statuses(files [2]File) ! {
	if history.boots.len == 0 {
		return
	}
	for file in files {
		if file.size == 0 {
			continue
		}
		buffer := read_file_buffer(file, 0)!
		mut records := &RecordCursor{buffer: buffer}
		defer {
			unsafe {
				free(records)
				buffer.free()
			}
		}
		for {
			entry := records.next(ScanOptions{}) or { break }
			position := history.index_of(entry.boot_id)
			if position >= 0 {
				history.boots[position].status.record(entry)
			}
			entry.release_decoded()
		}
	}
}

// Select boots from newest to oldest by their last retained record. Then
// interpret all their retained probe events in chronological order using
// the same open files and size bounds.
fn boot_status_history_snapshot(files [2]File, limit int) !BootStatusHistory {
	mut history := BootStatusHistory{boots: []BootStatusEntry{cap: limit}}
	mut complete := false
	defer {
		if !complete {
			history.release()
		}
	}
	history.select_recent(files, limit)!
	history.read_statuses(files)!
	complete = true
	return history
}

pub fn (j Journal) boot_status_history(limit int) !BootStatusHistory {
	if limit < 1 || limit > max_boot_status_history {
		return error('diagnostics boot-status-history requires 1 to ${max_boot_status_history} boots')
	}
	files := j.files()!
	defer {
		files[0].close()
		files[1].close()
	}
	return boot_status_history_snapshot(files, limit)
}
