// SPDX-License-Identifier: GPL-2.0-or-later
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
	mut status := BootStatus{}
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
			entry := records.next(selected) or { break }
			status.record(entry)
			entry.release_decoded()
		}
	}
	return status
}
