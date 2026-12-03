// SPDX-License-Identifier: GPL-2.0-or-later
module main

import desktop.activityproc
import desktop.processexits

const activity_diagnostic_samples = 60

type ActivityExitRecord = processexits.Record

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
	gpu_percent      ?f64
	rss_bytes        u64
	received_bytes   ?u64
	sent_bytes       ?u64
	disk_read_bytes  ?u64
	disk_write_bytes ?u64
	accounting       ?activityproc.ProcessAccounting
	wakeups          ?u64
	idle_dispatches  ?u64
	io_verified      bool
}

struct ActivityDiagnostics {
mut:
	samples  [activity_diagnostic_samples]ActivityDiagnosticSample
	first_ns u64
	next     int
	count    int
	// The identity of the last live, verified GPU baseline. A missed sample
	// clears it without dropping any completed intervals from History.
	gpu_baseline_id u64
}

fn (mut history ActivityDiagnostics) apply(row &ActivityRow, at_ns u64,
	io ActivityInspectorIoSnapshot, identity_verified bool, wakeups ?u64, idle_dispatches ?u64,
	accounting ?activityproc.ProcessAccounting) {
	gpu_id := if identity_verified && row.state != `Z` && row.gpu_time_ns != activity_gpu_unavailable {
		row.accounting_id
	} else {
		u64(0)
	}
	if at_ns == 0 {
		history.gpu_baseline_id = 0
		return
	}
	mut gpu_percent := ?f64(none)
	if history.count > 0 {
		latest := history.sample_at(0)
		if at_ns == latest.at_ns {
			if gpu_id != history.gpu_baseline_id || row.gpu_time_ns != latest.gpu_ns {
				history.gpu_baseline_id = 0
			}
			return
		}
		if at_ns < latest.at_ns {
			history = ActivityDiagnostics{}
		} else if gpu_id != 0 && gpu_id == history.gpu_baseline_id {
			gpu_percent = activity_gpu_engine_percent(row.gpu_time_ns, latest.gpu_ns,
				at_ns - latest.at_ns)
		}
	}
	if history.count == 0 { history.first_ns = at_ns }
	history.samples[history.next] = ActivityDiagnosticSample{
		at_ns:           at_ns
		cpu_ns:          row.cpu_time_ns
		gpu_ns:          row.gpu_time_ns
		gpu_percent:     gpu_percent
		rss_bytes:       row.memory_bytes
		received_bytes:  if io.valid[4] { io.values[4] } else { none }
		sent_bytes:      if io.valid[5] { io.values[5] } else { none }
		disk_read_bytes:  if identity_verified && io.valid[2] { io.values[2] } else { none }
		disk_write_bytes: if identity_verified && io.valid[3] { io.values[3] } else { none }
		accounting:       if identity_verified && row.state != `Z` { accounting } else { none }
		wakeups:         wakeups
		idle_dispatches:  idle_dispatches
		io_verified:      identity_verified
	}
	history.next = (history.next + 1) % activity_diagnostic_samples
	if history.count < activity_diagnostic_samples { history.count++ }
	history.gpu_baseline_id = gpu_id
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

fn (mut inspector ActivityInspector) append_history_cpu_rates(current ?activityproc.ProcessCpuTimes,
	previous ?activityproc.ProcessCpuTimes, elapsed_ns u64, columns int) {
	times := current or { return }
	earlier := previous or { return }
	user, system := times.utilization_since(earlier, elapsed_ns)
	if user == none && system == none { return }
	user_text := activity_diagnostic_cpu_percent_text(user)
	system_text := activity_diagnostic_cpu_percent_text(system)
	line := tr_fill2('activity.inspector.history_cpu_rates', user_text, system_text)
	activity_inspector_append_lines(mut inspector.diagnostic_lines, line, columns)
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

fn (mut inspector ActivityInspector) append_history_byte_rates(label string, incoming ?f64,
	outgoing ?f64, columns int) {
	if incoming == none && outgoing == none { return }
	incoming_text := activity_diagnostic_byte_rate_text(incoming)
	outgoing_text := activity_diagnostic_byte_rate_text(outgoing)
	line := tr_fill2(label, incoming_text, outgoing_text)
	activity_inspector_append_lines(mut inspector.diagnostic_lines, line, columns)
	unsafe { incoming_text.free() outgoing_text.free() line.free() }
}

fn (mut inspector ActivityInspector) append_history_count_rates(label string, first ?f64,
	second ?f64, columns int) {
	if first == none && second == none { return }
	first_text := activity_diagnostic_rate_text(first)
	second_text := activity_diagnostic_rate_text(second)
	line := tr_fill2(label, first_text, second_text)
	activity_inspector_append_lines(mut inspector.diagnostic_lines, line, columns)
	unsafe { first_text.free() second_text.free() line.free() }
}

fn (mut inspector ActivityInspector) append_history_rates(point ActivityDiagnosticSample,
	previous ActivityDiagnosticSample, columns int) {
	if point.at_ns <= previous.at_ns { return }
	elapsed := point.at_ns - previous.at_ns
	inspector.append_history_byte_rates('activity.inspector.history_disk_rates',
		activity_diagnostic_rate(point.disk_read_bytes, previous.disk_read_bytes, elapsed),
		activity_diagnostic_rate(point.disk_write_bytes, previous.disk_write_bytes, elapsed), columns)
	if point.io_verified && previous.io_verified {
		inspector.append_history_byte_rates('activity.inspector.history_network_rates',
			activity_diagnostic_rate(point.received_bytes, previous.received_bytes, elapsed),
			activity_diagnostic_rate(point.sent_bytes, previous.sent_bytes, elapsed), columns)
	}
	if current_accounting := point.accounting {
		if previous_accounting := previous.accounting {
			inspector.append_history_cpu_rates(current_accounting.cpu_times, previous_accounting.cpu_times,
				elapsed, columns)
			inspector.append_history_count_rates('activity.inspector.history_page_fault_rates',
				activity_diagnostic_rate(current_accounting.page_faults.minor, previous_accounting.page_faults.minor, elapsed),
				activity_diagnostic_rate(current_accounting.page_faults.major, previous_accounting.page_faults.major, elapsed), columns)
		}
	}
	inspector.append_history_count_rates('activity.inspector.history_rates',
		activity_diagnostic_rate(point.wakeups, previous.wakeups, elapsed),
		activity_diagnostic_rate(point.idle_dispatches, previous.idle_dispatches, elapsed), columns)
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
		at := activity_cpu_time_text(point.at_ns - inspector.diagnostics.first_ns)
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
		timestamp := tr_fill('activity.inspector.history_time', at)
		usage := tr_fill3('activity.inspector.history_usage', cpu, gpu, rss)
		counters := tr_fill3('activity.inspector.history_counters', received, sent, wakeups)
		activity_inspector_append_lines(mut inspector.diagnostic_lines, timestamp, columns)
		activity_inspector_append_lines(mut inspector.diagnostic_lines, usage, columns)
		if percent := point.gpu_percent {
			number := percent_text(percent)
			line := tr_fill('activity.inspector.history_gpu_percent', number)
			activity_inspector_append_lines(mut inspector.diagnostic_lines, line, columns)
			unsafe { number.free() line.free() }
		}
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
		if index + 1 < inspector.diagnostics.count {
			inspector.append_history_rates(point, inspector.diagnostics.sample_at(index + 1), columns)
		}
		unsafe {
			at.free()
			cpu.free()
			gpu.free()
			rss.free()
			received.free()
			sent.free()
			wakeups.free()
			timestamp.free()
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
