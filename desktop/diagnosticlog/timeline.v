// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module diagnosticlog

pub const max_timeline_buckets = 128
pub const min_timeline_bucket_ms = 1000

pub struct TimelineWindow {
pub:
	from_ms      i64
	bucket_ms    i64
	bucket_count int
}

pub fn (window TimelineWindow) validate() ! {
	if window.bucket_count < 1 || window.bucket_count > max_timeline_buckets {
		return error('diagnostics timeline bucket count must be 1 to ${max_timeline_buckets}')
	}
	if window.bucket_ms < min_timeline_bucket_ms {
		return error('diagnostics timeline bucket width must be at least ${min_timeline_bucket_ms} milliseconds')
	}
	if window.from_ms < 0 || window.bucket_ms > (max_i64 - window.from_ms) / window.bucket_count {
		return error('diagnostics timeline exceeds the supported uptime range')
	}
}

fn (window TimelineWindow) scan_options(options ScanOptions) !ScanOptions {
	window.validate()!
	if options.uptime_from_ms != none || options.uptime_to_ms != none {
		return error('diagnostics timeline derives its uptime bounds from its window')
	}
	return ScanOptions{
		...options
		uptime_from_ms: window.from_ms
		uptime_to_ms:   window.from_ms + window.bucket_ms * window.bucket_count - 1
	}
}

pub struct Timeline {
pub:
	version        int = 1
	uptime_from_ms i64
	bucket_ms      i64
	buckets        [][]Count
}

pub fn (timeline &Timeline) release() {
	unsafe {
		for bucket in timeline.buckets { bucket.free() }
		timeline.buckets.free()
	}
}

// Use one retained snapshot for the selected boot and all counts. Each
// bucket includes its lower uptime bound and excludes its upper bound.
pub fn (j Journal) timeline(window TimelineWindow, options ScanOptions) !Timeline {
	bounded := window.scan_options(options)!
	bounded.validate(true)!
	files := j.files()!
	defer {
		files[0].close()
		files[1].close()
	}
	selected := bounded.resolve_retained_boot(files)!
	defer { if bounded.previous_to_boot_id != '' { unsafe { selected.boot_id.free() } } }
	mut counts := [max_timeline_buckets][kind_count]int{}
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
			entry := records.next(selected) or { break }
			index := int((entry.uptime_ms - window.from_ms) / window.bucket_ms)
			counts[index][int(entry.kind)]++
			entry.release_decoded()
		}
	}
	mut buckets := [][]Count{cap: window.bucket_count}
	for index in 0 .. window.bucket_count {
		buckets << summary_counts(counts[index]).events
	}
	return Timeline{
		uptime_from_ms: window.from_ms
		bucket_ms:      window.bucket_ms
		buckets:        buckets
	}
}

pub struct TimelineComparison {
pub:
	version        int = 1
	uptime_from_ms i64
	bucket_ms      i64
	buckets        [][]BootEventComparison
}

pub fn (comparison &TimelineComparison) release() {
	unsafe {
		for bucket in comparison.buckets { bucket.free() }
		comparison.buckets.free()
	}
}

// Count matching events in corresponding intervals from two retained boots.
pub fn (j Journal) compare_timelines(window TimelineWindow, before_id string, after_id string,
	options ScanOptions) !TimelineComparison {
	validate_boot_pair(before_id, after_id, 'compare-timelines')!
	return j.compare_retained_timelines(window, before_id, after_id, options)
}

pub fn (j Journal) compare_current_previous_timelines(window TimelineWindow, current_id string,
	options ScanOptions) !TimelineComparison {
	if !valid_boot_id(current_id) {
		return error('diagnostics compare-timelines requires a canonical lowercase current boot UUID')
	}
	return j.compare_retained_timelines(window, '', current_id, options)
}

fn (j Journal) compare_retained_timelines(window TimelineWindow, requested_before_id string,
	after_id string, options ScanOptions) !TimelineComparison {
	if options.boot_id != '' || options.previous_to_boot_id != '' {
		return error('diagnostics compare-timelines does not accept other boot selectors')
	}
	bounded := window.scan_options(options)!
	bounded.validate_filters()!
	files := j.files()!
	defer {
		files[0].close()
		files[1].close()
	}
	return compare_timeline_snapshot(files, window, requested_before_id, after_id, bounded)
}

fn compare_timeline_snapshot(files [2]File, window TimelineWindow, requested_before_id string,
	after_id string, bounded ScanOptions) !TimelineComparison {
	mut counts := []BootBucketCounts{len: window.bucket_count}
	defer { unsafe { counts.free() } }
	count_boot_events(files, requested_before_id, after_id, bounded, window.bucket_ms, mut counts)!
	mut buckets := [][]BootEventComparison{cap: window.bucket_count}
	for index in 0 .. window.bucket_count {
		buckets << counts[index].events()
	}
	return TimelineComparison{
		uptime_from_ms: window.from_ms
		bucket_ms:      window.bucket_ms
		buckets:        buckets
	}
}
