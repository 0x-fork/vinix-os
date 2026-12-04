// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.activityproc
import desktop.processexits

const activity_diagnostic_samples = 60

type ActivityExitRecord = processexits.Record

struct ActivityResidentChange {
	bytes     u64
	decreased bool
}

fn activity_resident_change(current u64, previous u64) ActivityResidentChange {
	if current < previous {
		return ActivityResidentChange{bytes: previous - current, decreased: true}
	}
	return ActivityResidentChange{bytes: current - previous}
}

fn activity_exit_record(accounting_id u64) ?ActivityExitRecord {
	if accounting_id == 0 { return none }
	mut table := processexits.Table{}
	if !table.read() { return none }
	return ActivityExitRecord(table.find(accounting_id)?)
}

struct ActivityDiagnosticSample {
	at_ns            u64
	cpu_ns           u64
	gpu_ns           u64
	rss_bytes        u64
	received_bytes   ?u64
	sent_bytes       ?u64
	disk_read_bytes  ?u64
	disk_write_bytes ?u64
	accounting       ?activityproc.ProcessAccounting
	wakeups          ?u64
	idle_dispatches  ?u64
mut:
	rate_from_previous bool
	gpu_percent        ?f64
	resident_change    ?ActivityResidentChange
}

struct ActivityDiagnostics {
mut:
	samples  [activity_diagnostic_samples]ActivityDiagnosticSample
	first_ns u64
	next     int
	count    int
	// The identity of the last live, verified baseline. A missed sample
	// clears it without dropping any completed intervals from History.
	rate_baseline_id u64
}

fn (mut history ActivityDiagnostics) break_rate_interval() {
	history.rate_baseline_id = 0
}

fn (mut history ActivityDiagnostics) apply(row &ActivityRow, at_ns u64,
	io ActivityInspectorIoSnapshot, identity_verified bool, wakeups ?u64, idle_dispatches ?u64,
	accounting ?activityproc.ProcessAccounting) {
	if at_ns == 0 {
		history.break_rate_interval()
		return
	}
	live_verified := identity_verified && row.state != `Z`
	identity := if live_verified { row.accounting_id } else { u64(0) }
	mut point := ActivityDiagnosticSample{
		at_ns:           at_ns
		cpu_ns:          row.cpu_time_ns
		gpu_ns:          row.gpu_time_ns
		rss_bytes:       row.memory_bytes
		received_bytes:  if io.valid[4] { io.values[4] } else { none }
		sent_bytes:      if io.valid[5] { io.values[5] } else { none }
		disk_read_bytes:  if identity_verified && io.valid[2] { io.values[2] } else { none }
		disk_write_bytes: if identity_verified && io.valid[3] { io.values[3] } else { none }
		accounting:       if live_verified { accounting } else { none }
		wakeups:         wakeups
		idle_dispatches:  idle_dispatches
	}
	if history.count > 0 {
		mut latest := history.sample_at(0)
		if at_ns < latest.at_ns {
			history.break_rate_interval()
			return
		}
		if at_ns == latest.at_ns {
			// Ignore an identical reread. A conflicting observation breaks the
			// next interval while preserving rates already recorded for this point.
			latest.rate_from_previous = false
			latest.gpu_percent = none
			latest.resident_change = none
			if identity != history.rate_baseline_id || latest != point {
				history.break_rate_interval()
			}
			return
		}
		if identity != 0 && identity == history.rate_baseline_id {
			point.rate_from_previous = true
			point.gpu_percent = activity_gpu_engine_percent(point.gpu_ns, latest.gpu_ns,
				at_ns - latest.at_ns)
			point.resident_change = activity_resident_change(point.rss_bytes, latest.rss_bytes)
		}
	} else {
		history.first_ns = at_ns
	}
	history.samples[history.next] = point
	history.next = (history.next + 1) % activity_diagnostic_samples
	if history.count < activity_diagnostic_samples { history.count++ }
	history.rate_baseline_id = identity
}

fn (history &ActivityDiagnostics) sample_at(index int) ActivityDiagnosticSample {
	return history.samples[(history.next + activity_diagnostic_samples - index - 1) % activity_diagnostic_samples]
}

fn activity_cgroup_path(data string) string {
	if !data.starts_with('0::/') || data.len < 5 || data[data.len - 1] != `\n` {
		return ''
	}
	for index in 3 .. data.len - 1 {
		if data[index] < 0x20 || data[index] == 0x7f { return '' }
	}
	return unsafe { tos(data.str + 3, data.len - 4).clone() }
}

fn activity_diagnostic_counter(value ?u64) string {
	return if count := value { count.str() } else { tr('activity.inspector.io.unknown').clone() }
}

fn activity_diagnostic_rate(current ?u64, previous ?u64, elapsed_ns u64) ?f64 {
	count := current?
	before := previous?
	if elapsed_ns == 0 || count < before { return none }
	return f64(count - before) * 1_000_000_000.0 / f64(elapsed_ns)
}

fn activity_diagnostic_rate_text(rate ?f64) string {
	count := rate or { return tr('activity.inspector.io.unknown').clone() }
	number := activity_count_rate_text(count)
	text := tr_fill('activity.resources.rate', number)
	unsafe { number.free() }
	return text
}

fn activity_diagnostic_cpu_percent_text(rate ?f64) string {
	percent := rate or { return tr('activity.inspector.io.unknown').clone() }
	number := percent_text(percent)
	text := tr_fill('activity.inspector.history_cpu_percent', number)
	unsafe { number.free() }
	return text
}

fn activity_inspector_append_cpu_rates(mut lines []string, current ?activityproc.ProcessCpuTimes,
	previous ?activityproc.ProcessCpuTimes, elapsed_ns u64, columns int) {
	times := current or { return }
	earlier := previous or { return }
	user, system := times.utilization_since(earlier, elapsed_ns)
	if user == none && system == none { return }
	user_text := activity_diagnostic_cpu_percent_text(user)
	system_text := activity_diagnostic_cpu_percent_text(system)
	line := tr_fill2('activity.inspector.history_cpu_rates', user_text, system_text)
	activity_inspector_append_lines(mut lines, line, columns)
	unsafe { user_text.free() system_text.free() line.free() }
}

fn activity_diagnostic_byte_rate_text(rate ?f64) string {
	bytes := rate or { return tr('activity.inspector.io.unknown').clone() }
	if bytes > 0 && bytes < 1 {
		size := tr_fill('files.size.bytes', '<1')
		text := tr_fill('activity.resources.rate', size)
		unsafe { size.free() }
		return text
	}
	return activity_byte_rate_text(bytes)
}

fn activity_inspector_append_byte_rates(mut lines []string, label string, incoming ?f64,
	outgoing ?f64, columns int) {
	if incoming == none && outgoing == none { return }
	incoming_text := activity_diagnostic_byte_rate_text(incoming)
	outgoing_text := activity_diagnostic_byte_rate_text(outgoing)
	line := tr_fill2(label, incoming_text, outgoing_text)
	activity_inspector_append_lines(mut lines, line, columns)
	unsafe { incoming_text.free() outgoing_text.free() line.free() }
}

fn activity_inspector_append_count_rates(mut lines []string, label string, first ?f64,
	second ?f64, columns int) {
	if first == none && second == none { return }
	first_text := activity_diagnostic_rate_text(first)
	second_text := activity_diagnostic_rate_text(second)
	line := tr_fill2(label, first_text, second_text)
	activity_inspector_append_lines(mut lines, line, columns)
	unsafe { first_text.free() second_text.free() line.free() }
}

fn (history &ActivityDiagnostics) append_interval_rates(mut lines []string,
	point ActivityDiagnosticSample, index int, columns int) {
	if !point.rate_from_previous || index + 1 >= history.count { return }
	previous := history.sample_at(index + 1)
	elapsed := point.at_ns - previous.at_ns
	activity_inspector_append_byte_rates(mut lines, 'activity.inspector.history_disk_rates',
		activity_diagnostic_rate(point.disk_read_bytes, previous.disk_read_bytes, elapsed),
		activity_diagnostic_rate(point.disk_write_bytes, previous.disk_write_bytes, elapsed), columns)
	activity_inspector_append_byte_rates(mut lines, 'activity.inspector.history_network_rates',
		activity_diagnostic_rate(point.received_bytes, previous.received_bytes, elapsed),
		activity_diagnostic_rate(point.sent_bytes, previous.sent_bytes, elapsed), columns)
	if current_accounting := point.accounting {
		if previous_accounting := previous.accounting {
			activity_inspector_append_cpu_rates(mut lines, current_accounting.cpu_times, previous_accounting.cpu_times,
				elapsed, columns)
			activity_inspector_append_count_rates(mut lines, 'activity.inspector.history_page_fault_rates',
				activity_diagnostic_rate(current_accounting.page_faults.minor, previous_accounting.page_faults.minor, elapsed),
				activity_diagnostic_rate(current_accounting.page_faults.major, previous_accounting.page_faults.major, elapsed), columns)
		}
	}
	activity_inspector_append_count_rates(mut lines, 'activity.inspector.history_rates',
		activity_diagnostic_rate(point.wakeups, previous.wakeups, elapsed),
		activity_diagnostic_rate(point.idle_dispatches, previous.idle_dispatches, elapsed), columns)
}

fn activity_inspector_append_gpu_rate(mut lines []string, rate ?f64, columns int) {
	percent := rate or { return }
	number := percent_text(percent)
	line := tr_fill('activity.inspector.history_gpu_percent', number)
	activity_inspector_append_lines(mut lines, line, columns)
	unsafe { number.free() line.free() }
}

fn activity_inspector_append_history_time(mut lines []string, elapsed_ns u64, columns int) {
	at := activity_cpu_time_text(elapsed_ns)
	timestamp := tr_fill('activity.inspector.history_time', at)
	activity_inspector_append_lines(mut lines, timestamp, columns)
	unsafe { at.free() timestamp.free() }
}

fn activity_inspector_append_resident_change(mut lines []string, change ?ActivityResidentChange,
	columns int) {
	delta := change or { return }
	bytes := delta.bytes.str()
	sign := if delta.decreased { '-' } else if delta.bytes > 0 { '+' } else { '' }
	signed := sign + bytes
	size := tr_fill('files.size.bytes', signed)
	line := tr_fill('activity.inspector.history_resident_change', size)
	activity_inspector_append_lines(mut lines, line, columns)
	unsafe { bytes.free() signed.free() size.free() line.free() }
}

fn (history &ActivityDiagnostics) report_history(include_resident_change bool) string {
	if history.count == 0 { return '' }
	// Preserve the History rows without applying the window's line wrapping.
	mut lines := []string{}
	activity_inspector_append_lines(mut lines, tr('activity.inspector.history'), max_i32)
	for index in 0 .. history.count {
		point := history.sample_at(index)
		activity_inspector_append_history_time(mut lines, point.at_ns - history.first_ns, max_i32)
		if include_resident_change {
			activity_inspector_append_resident_change(mut lines, point.resident_change, max_i32)
		}
		activity_inspector_append_gpu_rate(mut lines, point.gpu_percent, max_i32)
		history.append_interval_rates(mut lines, point, index, max_i32)
	}
	text := lines.join('\n')
	report := '\n${text}\n'
	activity_inspector_free_lines(mut lines)
	unsafe { lines.free() text.free() }
	return report
}

fn (mut inspector ActivityInspector) rebuild_diagnostics() {
	columns := if inspector.width > 160 { (inspector.width - 36) / 7 } else { 20 }
	activity_inspector_free_lines(mut inspector.diagnostic_lines)
	group := tr_fill('activity.inspector.resource_group', if inspector.cgroup != '' {
		inspector.cgroup
	} else {
		tr('activity.inspector.not_available')
	})
	activity_inspector_append_lines(mut inspector.diagnostic_lines, group, columns)
	unsafe { group.free() }
	if inspector.exited {
		activity_inspector_append_lines(mut inspector.diagnostic_lines, tr('activity.inspector.exited'), columns)
	} else {
		adjustment := if number := inspector.oom_adjustment {
			number.str()
		} else {
			tr('activity.inspector.not_available').clone()
		}
		line := tr_fill('activity.inspector.oom_adjustment', adjustment)
		activity_inspector_append_lines(mut inspector.diagnostic_lines, line, columns)
		unsafe { adjustment.free() line.free() }
	}
	if final := inspector.final_usage {
		inspector.append_final_usage(final, columns)
	}
	if inspector.diagnostics.count > 0 {
		activity_inspector_append_lines(mut inspector.diagnostic_lines, tr('activity.inspector.history'), columns)
	}
	for index in 0 .. inspector.diagnostics.count {
		point := inspector.diagnostics.sample_at(index)
		cpu := activity_cpu_time_text(point.cpu_ns)
		gpu := if point.gpu_ns != activity_gpu_unavailable {
			activity_cpu_time_text(point.gpu_ns)
		} else {
			tr('activity.inspector.io.unknown').clone()
		}
		rss := human_size(point.rss_bytes)
		received := activity_diagnostic_counter(point.received_bytes)
		sent := activity_diagnostic_counter(point.sent_bytes)
		wakeups := activity_diagnostic_counter(point.wakeups)
		usage := tr_fill3('activity.inspector.history_usage', cpu, gpu, rss)
		counters := tr_fill3('activity.inspector.history_counters', received, sent, wakeups)
		activity_inspector_append_history_time(mut inspector.diagnostic_lines,
			point.at_ns - inspector.diagnostics.first_ns, columns)
		activity_inspector_append_lines(mut inspector.diagnostic_lines, usage, columns)
		activity_inspector_append_resident_change(mut inspector.diagnostic_lines, point.resident_change, columns)
		activity_inspector_append_gpu_rate(mut inspector.diagnostic_lines, point.gpu_percent, columns)
		if accounting := point.accounting {
			if times := accounting.cpu_times {
				user := activity_cpu_time_text(times.user_ns)
				system := activity_cpu_time_text(times.system_ns)
				line := tr_fill2('activity.inspector.history_cpu_times', user, system)
				activity_inspector_append_lines(mut inspector.diagnostic_lines, line, columns)
				unsafe { user.free() system.free() line.free() }
			}
		}
		activity_inspector_append_lines(mut inspector.diagnostic_lines, counters, columns)
		if dispatches := point.idle_dispatches {
			count := dispatches.str()
			line := tr_fill('activity.inspector.idle_dispatches', count)
			activity_inspector_append_lines(mut inspector.diagnostic_lines, line, columns)
			unsafe {
				count.free()
				line.free()
			}
		}
		inspector.diagnostics.append_interval_rates(mut inspector.diagnostic_lines, point, index, columns)
		unsafe {
			cpu.free()
			gpu.free()
			rss.free()
			received.free()
			sent.free()
			wakeups.free()
			usage.free()
			counters.free()
		}
	}
	inspector.clamp_scroll()
}

fn (mut inspector ActivityInspector) append_final_usage(record ActivityExitRecord, columns int) {
	cpu := activity_cpu_time_text(record.cpu_ns)
	gpu := if record.gpu_ns != activity_gpu_unavailable {
		activity_cpu_time_text(record.gpu_ns)
	} else {
		tr('activity.inspector.io.unknown').clone()
	}
	peak_rss := human_size(record.peak_rss_bytes)
	received := record.received_bytes.str()
	sent := record.sent_bytes.str()
	wakeups := record.wakeups.str()
	usage := tr_fill3('activity.inspector.final_usage', cpu, gpu, peak_rss)
	counters := tr_fill3('activity.inspector.history_counters', received, sent, wakeups)
	activity_inspector_append_lines(mut inspector.diagnostic_lines, usage, columns)
	activity_inspector_append_lines(mut inspector.diagnostic_lines, counters, columns)
	unsafe {
		cpu.free()
		gpu.free()
		peak_rss.free()
		received.free()
		sent.free()
		wakeups.free()
		usage.free()
		counters.free()
	}
}
