// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module diagnosticlog

pub struct BootCount {
pub:
	boot_id string
pub mut:
	records int
}

pub struct BootInventory {
pub:
	version int = 1
pub mut:
	boots            []BootCount
	untagged_records int
}

pub fn (inventory &BootInventory) release() {
	unsafe {
		for boot in inventory.boots {
			boot.boot_id.free()
		}
		inventory.boots.free()
	}
}

// Group matching rows in a single retained snapshot. Keep boot identifiers
// in order of their first matching record.
pub fn (j Journal) boot_inventory(options ScanOptions) !BootInventory {
	options.validate(false)!
	files := j.files()!
	defer {
		files[0].close()
		files[1].close()
	}
	mut inventory := BootInventory{}
	unsafe { inventory.boots.flags |= .noslices }
	mut positions := map[string]int{}
	defer { unsafe { positions.free() } }
	for file in files {
		if file.size == 0 { continue }
		buffer := read_file_buffer(file, 0) or {
			inventory.release()
			return err
		}
		mut records := &RecordCursor{ buffer: buffer }
		defer {
			unsafe {
				free(records)
				buffer.free()
			}
		}
		for {
			entry := records.next(options) or { break }
			if entry.boot_id == '' {
				inventory.untagged_records++
			} else if position := positions[entry.boot_id] {
				inventory.boots[position].records++
			} else {
				positions[entry.boot_id] = inventory.boots.len
				inventory.boots << BootCount{entry.boot_id.clone(), 1}
			}
			entry.release_decoded()
		}
	}
	return inventory
}

pub struct BootEventComparison {
pub:
	kind Kind
	before int
	after int
	delta int
}

pub struct BootComparison {
pub:
	version int = 1
	events []BootEventComparison
}

fn validate_boot_pair(before_id string, after_id string, command string) ! {
	if !valid_boot_id(before_id) || !valid_boot_id(after_id) {
		return error('diagnostics ${command} requires two canonical lowercase boot UUIDs')
	}
	if before_id == after_id {
		return error('diagnostics ${command} requires two distinct boot UUIDs')
	}
}

// Compare count-only event totals for two distinct boot IDs in one retained snapshot.
// A boot must have at least one retained record, independently of the count filters.
pub fn (j Journal) compare_boots(before_id string, after_id string, options ScanOptions) !BootComparison {
	validate_boot_pair(before_id, after_id, 'compare-boots')!
	if options.boot_id != '' || options.previous_to_boot_id != '' {
		return error('diagnostics compare-boots takes its two boot UUIDs as positional arguments')
	}
	return j.compare_retained_boots(before_id, after_id, options)
}

// Resolve the previous boot from the same retained snapshot used for both counts.
pub fn (j Journal) compare_current_previous_boots(current_id string, options ScanOptions) !BootComparison {
	if !valid_boot_id(current_id) {
		return error('diagnostics compare-boots requires a canonical lowercase current boot UUID')
	}
	if options.boot_id != '' || options.previous_to_boot_id != '' {
		return error('diagnostics compare-boots --current-vs-previous does not accept other boot selectors')
	}
	return j.compare_retained_boots('', current_id, options)
}

fn (j Journal) compare_retained_boots(requested_before_id string, after_id string, options ScanOptions) !BootComparison {
	options.validate_filters()!
	files := j.files()!
	defer {
		files[0].close()
		files[1].close()
	}
	return compare_boot_snapshot(files, requested_before_id, after_id, options)
}

fn compare_boot_snapshot(files [2]File, requested_before_id string, after_id string, options ScanOptions) !BootComparison {
	mut counts := []BootBucketCounts{len: 1}
	defer { unsafe { counts.free() } }
	count_boot_events(files, requested_before_id, after_id, options, 0, mut counts)!
	return BootComparison{events: counts[0].events()}
}

struct BootBucketCounts {
mut:
	by_boot [2][kind_count]int
}

fn (bucket &BootBucketCounts) events() []BootEventComparison {
	mut events := []BootEventComparison{cap: kind_count}
	$for kind in Kind.values {
		before := bucket.by_boot[0][kind.value]
		after := bucket.by_boot[1][kind.value]
		if before > 0 || after > 0 {
			events << BootEventComparison{kind.value, before, after, after - before}
		}
	}
	return events
}

// A zero bucket width collects the entire filtered interval into one bucket.
fn count_boot_events(files [2]File, requested_before_id string, after_id string, options ScanOptions,
	bucket_ms i64, mut counts []BootBucketCounts) ! {
	before_id := if requested_before_id == '' {
		previous_boot_in_snapshot(files, after_id)!
	} else {
		requested_before_id
	}
	defer { if requested_before_id == '' { unsafe { before_id.free() } } }
	mut found := [2]bool{}
	from_ms := options.uptime_from_ms or { i64(0) }
	for file in files {
		if file.size == 0 { continue }
		buffer := read_file_buffer(file, 0)!
		mut records := &RecordCursor{ buffer: buffer }
		defer {
			unsafe {
				free(records)
				buffer.free()
			}
		}
		for {
			entry := records.next(ScanOptions{}) or { break }
			if entry.boot_id == before_id || entry.boot_id == after_id {
				position := if entry.boot_id == before_id { 0 } else { 1 }
				found[position] = true
				wanted_kind := options.kind or { entry.kind }
				if entry.kind == wanted_kind && (options.component == '' || entry.component == options.component)
					&& options.includes_uptime(entry.uptime_ms) {
					bucket := if bucket_ms == 0 { 0 } else { int((entry.uptime_ms - from_ms) / bucket_ms) }
					counts[bucket].by_boot[position][int(entry.kind)]++
				}
			}
			entry.release_decoded()
		}
	}
	if !found[0] {
		return error('before boot is not retained in this diagnostics journal')
	}
	if !found[1] {
		return error('after boot is not retained in this diagnostics journal')
	}
}
