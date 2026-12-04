// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module diagnosticlog

pub struct RetentionFile {
pub:
	present bool
	bytes   i64
pub mut:
	records          int
	ignored_lines    int
	incomplete_bytes int
}

pub struct RetentionReport {
pub:
	version        int = 1
	max_file_bytes int = journal_limit
	previous       RetentionFile
	active         RetentionFile
}

fn retention_for_file(file File) !RetentionFile {
	mut report := RetentionFile{ present: file.fd >= 0, bytes: file.size }
	if file.size == 0 { return report }
	buffer := read_file_buffer(file, 0)!
	defer { unsafe { buffer.free() } }
	mut start := 0
	for end, byte in buffer {
		if byte != `\n` { continue }
		if entry := record_from_line(buffer, start, end, ScanOptions{}) {
			report.records++
			entry.release_decoded()
		} else {
			report.ignored_lines++
		}
		start = end + 1
	}
	report.incomplete_bytes = buffer.len - start
	return report
}

// Read both segments from one private journal snapshot and aggregate counts.
pub fn (j Journal) retention() !RetentionReport {
	files := j.files()!
	defer {
		files[0].close()
		files[1].close()
	}
	return RetentionReport{
		previous: retention_for_file(files[0])!
		active:   retention_for_file(files[1])!
	}
}
