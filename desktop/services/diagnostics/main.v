// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.diagnosticlog
import json2
import os
import time
import tools.accounts.trialboot

#include <fcntl.h>
#include <sys/ioctl.h>
#include <unistd.h>

fn C.ioctl(int, u64, ...voidptr) int

const scope_options = '[--system|--session]'
const retention_usage = 'retention ${scope_options}'
const journal_options = '${scope_options} [--current-boot] [--kind KIND]'
const retained_options = '${scope_options} [--current-boot|--previous-boot|--boot-id UUID] [--kind KIND]'
const component_option = ' [--component NAME]'
const follow_replay_option = ' [--include-retained]'
const uptime_options = ' [--uptime-from-ms MS] [--uptime-to-ms MS]'
const export_last_option = ' [--last N]'
const timeline_syntax = 'export-timeline BUCKET_MS BUCKET_COUNT'
const compare_timelines_syntax = 'compare-timelines BEFORE_UUID AFTER_UUID BUCKET_MS BUCKET_COUNT'
const compare_previous_timelines_syntax = 'compare-timelines --current-vs-previous BUCKET_MS BUCKET_COUNT'
const timeline_start_option = ' [--uptime-from-ms MS]'
const uptime_error = 'diagnostics uptime bounds must be decimal milliseconds from 0 to 9223372036854775807'
const boots_options = '${scope_options} [--kind KIND]'
const boots_usage = 'boots ${boots_options}${component_option}'
const compare_boots_syntax = 'compare-boots BEFORE_UUID AFTER_UUID'
const compare_boots_usage = '${compare_boots_syntax} ${boots_options}${component_option}${uptime_options}'
const compare_previous_selector = '--current-vs-previous'
const compare_previous_syntax = 'compare-boots ${compare_previous_selector}'
const compare_previous_usage = '${compare_previous_syntax} ${boots_options}${component_option}${uptime_options}'
const help = 'Usage\n  vinix-diagnostics show ${retained_options}${component_option}${uptime_options}\n  vinix-diagnostics tail N ${retained_options}${component_option}${uptime_options}\n  vinix-diagnostics ${boots_usage}\n  vinix-diagnostics ${retention_usage}\n  vinix-diagnostics ${boot_status_usage}\n  vinix-diagnostics ${compare_boot_status_usage}\n  vinix-diagnostics ${boot_status_history_usage}\n  vinix-diagnostics ${export_boot_status_usage}\n  vinix-diagnostics ${compare_boots_usage}\n  vinix-diagnostics ${compare_previous_usage}\n  vinix-diagnostics export ${retained_options}${component_option}${uptime_options}${export_last_option}\n  vinix-diagnostics ${timeline_syntax} ${retained_options}${component_option}${timeline_start_option}\n  vinix-diagnostics ${compare_timelines_syntax} ${boots_options}${component_option}${timeline_start_option}\n  vinix-diagnostics ${compare_previous_timelines_syntax} ${boots_options}${component_option}${timeline_start_option}\n  vinix-diagnostics follow SECONDS ${journal_options}${component_option}${follow_replay_option}\n  vinix-diagnostics ${cpu_sample_syntax}\n  vinix-diagnostics ${system_io_syntax}\n  vinix-diagnostics memory-json\n  vinix-diagnostics kinds\n  vinix-diagnostics inspect PID [--thread TID]\n  vinix-diagnostics ${process_threads_syntax}\n  vinix-diagnostics ${process_cpu_syntax}\n  vinix-diagnostics ${process_cpu_delta_syntax}\n  vinix-diagnostics ${process_resident_syntax}\n  vinix-diagnostics ${process_resident_delta_syntax}\n  vinix-diagnostics ${process_page_faults_syntax}\n  vinix-diagnostics ${process_page_faults_delta_syntax}\n  vinix-diagnostics ${process_io_syntax}\n  vinix-diagnostics ${process_io_delta_syntax}\n  vinix-diagnostics ${process_group_syntax}\n  vinix-diagnostics ${process_group_placement_syntax}\n  vinix-diagnostics ${process_group_memory_syntax}\n  vinix-diagnostics ${process_group_topology_syntax}\n  vinix-diagnostics ${process_group_io_limits_syntax}\n  vinix-diagnostics ${process_group_delta_syntax}\n  vinix-diagnostics ${group_pressure_syntax}\n  vinix-diagnostics ${group_pressure_observe_syntax}\n  vinix-diagnostics ${group_pressure_filter_syntax}\n  vinix-diagnostics ${group_pressure_export_syntax}\n  vinix-diagnostics observe PID [--thread TID] SECONDS [--stack]\n  vinix-diagnostics ${observation_summary_syntax}\n  vinix-diagnostics ${observe_threads_syntax}\n  vinix-diagnostics stack PID [--thread TID]\n  vinix-diagnostics process-exits-json\n  vinix-diagnostics ${process_exit_export_usage}\n  vinix-diagnostics failures\n  vinix-diagnostics ${failure_export_usage}\n  vinix-diagnostics crashes\n  vinix-diagnostics ${crash_export_usage}\n  vinix-diagnostics installed-ready CHALLENGE\n\nshow prints private JSON Lines records. export prints aggregate event counts.\nexport --last N counts only the last 1 to ${diagnosticlog.max_tail_records} matching retained records.\nexport-timeline counts events in successive uptime buckets for one boot.\ncompare-timelines compares the same uptime buckets across two retained boots.\ntail prints the last 1 to ${diagnosticlog.max_tail_records} matching retained records in journal order.\nboots lists the identifiers and record counts in the retained journal.\nretention reports the file size limit, byte usage and record counts for both private journal files.\nboot-status reports the retained root desktop boot probe outcome.\ncompare-boot-status compares two desktop boot probe outcomes from one journal snapshot.\nboot-status-history reports up to ${diagnosticlog.max_boot_status_history} retained desktop boot outcomes from one system journal snapshot.\nexport-boot-status counts outcomes from up to ${diagnosticlog.max_boot_status_history} retained boots without identifiers or timings.\ncompare-boots reports changes in event counts between two retained boots. --current-vs-previous selects both from one journal snapshot.\nfollow streams new private records for 1 to 30 seconds. --include-retained replays the existing snapshot first.\nRoot reads the system journal by default. Other users read their session journal.\n--current-boot limits journal commands to records from this boot.\n--previous-boot selects the most recent retained boot other than the running boot.\n--boot-id UUID selects one retained boot for show, tail or export.\nUptime bounds are inclusive milliseconds. Show, tail and export require a boot selector. compare-boots applies the same bounds to each boot.\ncpu-json measures aggregate and per-CPU utilization for 1 to 10 seconds.\nsystem-io-json measures completed disk and network bytes over 1 to 10 seconds.\nmemory-json reports live RAM, swap and memory pressure counters.\nkinds lists names accepted by --kind.\n--component selects records with an exact component identifier.\ninspect prints a read-only snapshot of an accessible task.\nprocess-threads-json lists up to ${max_process_threads} authorized threads with scheduling states and syscall numbers.\nprocess-cpu-json reports user and system CPU time for an accessible live process.\nprocess-cpu-delta-json measures changes to those counters for 1 to 10 seconds.\nprocess-resident-json reports live resident memory for an accessible process.\nprocess-resident-delta-json measures increases or decreases in resident memory over 1 to 10 seconds.\nprocess-page-faults-json reports minor and major faults for an accessible live process.\nprocess-page-faults-delta-json measures changes to those counters for 1 to 10 seconds.\nprocess-io-json reports live counters for an accessible process.\nprocess-io-delta-json measures counter changes for one process over 1 to 10 seconds.\nprocess-group-json reports counters from the verified cgroup of an accessible process.\nprocess-group-placement-json reports CPU and memory-node placement and controllers for a verified cgroup.\nprocess-group-memory-json reports charged and peak memory, swap limits and OOM policy for a verified cgroup.\nprocess-group-topology-json reports descendants, topology limits and freeze state for a verified cgroup.\nprocess-group-io-limits-json reports configured disk bandwidth and IOPS limits per device.\nprocess-group-delta-json measures cgroup counter changes for 1 to 10 seconds.\nwait-process-group-pressure waits up to 30 seconds for the next verified cgroup pressure notification.\nobserve-process-group-pressure records up to ${max_group_pressure_updates} verified cgroup pressure updates in one bounded interval.\nobserve-process-group-pressure-for counts only updates for the selected resource.\nexport-process-group-pressure prints shareable counts from one bounded cgroup pressure observation.\nobserve samples the same task once a second for 1 to 30 seconds. --stack adds its user stack to each sample.\nobserve-summary reports aggregate states and repeated waits for the same authorized task.\nobserve-threads-summary reports counts across the verified threads of one process for 1 to ${max_thread_observation_seconds} seconds.\nstack prints a bounded private sample of user instruction addresses.\nprocess-exits-json reports final resource counters for accessible recent process exits.\nexport-process-exits totals retained exit outcomes and resource use. Uptime bounds are inclusive.\nfailures lists accessible recent signal deaths and nonzero exits.\nexport-failures prints shareable counts for the caller from the current boot. Uptime bounds are inclusive.\ncrashes prints accessible recent synchronous user crash stacks.\nexport-crashes counts the caller\'s retained crash samples by signal from the current boot. Uptime bounds are inclusive.\ninstalled-ready prints the installed boot receipt after the current desktop first frame.'

// The desktop switches the console to KD_GRAPHICS on its first frame. The
// existing ARM watchdog still sends its deeper thread dump to the console.
fn graphics_mode() ?bool {
	fd := C.open(c'/dev/console', C.O_RDONLY | C.O_NONBLOCK | C.O_NOCTTY | C.O_CLOEXEC, 0)
	if fd < 0 {
		return none
	}
	defer { C.close(fd) }
	mut mode := 0
	if C.ioctl(fd, u64(0x4b3b), &mode) != 0 {
		return none
	}
	return mode == 1
}

fn watch_boot() ! {
	journal := diagnosticlog.system()!
	trialboot.prepare_first_frame() or { eprintln('vinix-diagnostics: ${err.msg()}') }
	journal.report(diagnosticlog.event(.boot_started, 'init', 0, 0))
	started := time.sys_mono_now()
	mut deadline := 45
	mut observable := false
	for {
		elapsed := int((time.sys_mono_now() - started) / time.second)
		if graphics := graphics_mode() {
			observable = true
			if graphics {
				journal.report(diagnosticlog.event(.desktop_ready, 'desktop', 0, elapsed))
				trialboot.publish_first_frame() or { eprintln('vinix-diagnostics: ${err.msg()}') }
				return
			}
		}
		if elapsed >= deadline {
			kind := if observable {
				diagnosticlog.Kind.desktop_timeout
			} else {
				diagnosticlog.Kind.desktop_probe_unavailable
			}
			journal.report(diagnosticlog.event(kind, 'desktop', 0, elapsed))
			if deadline == 90 {
				return
			}
			deadline = 90
		}
		time.sleep(time.second)
	}
}

fn show_event(event diagnosticlog.Event) {
	line := diagnosticlog.json_line(event)
	defer { unsafe { line.free() } }
	println(line)
}

fn show_followed_event(event diagnosticlog.Event) {
	show_event(event)
	flush_stdout()
}

fn uptime_bound(value string) ?i64 {
	if value.len == 0 || value.len > 19 { return none }
	mut parsed := u64(0)
	for byte in value {
		if byte < `0` || byte > `9` { return none }
		parsed = parsed * 10 + u64(byte - `0`)
	}
	if parsed > u64(max_i64) { return none }
	return i64(parsed)
}

struct UptimeWindow {
	from_ms i64
	to_ms   i64 = max_i64
}

fn export_uptime(args []string, usage string) !UptimeWindow {
	mut from_ms := ?i64(none)
	mut to_ms := ?i64(none)
	for at := 0; at < args.len; at += 2 {
		if at + 1 == args.len {
			return error('usage: vinix-diagnostics ${usage}')
		}
		if args[at] == '--uptime-from-ms' && from_ms == none {
			from_ms = uptime_bound(args[at + 1]) or { return error(uptime_error) }
		} else if args[at] == '--uptime-to-ms' && to_ms == none {
			to_ms = uptime_bound(args[at + 1]) or { return error(uptime_error) }
		} else {
			return error('usage: vinix-diagnostics ${usage}')
		}
	}
	window := UptimeWindow{from_ms or { 0 }, to_ms or { max_i64 }}
	if window.from_ms > window.to_ms {
		return error('diagnostics uptime lower bound exceeds upper bound')
	}
	return window
}

fn (window UptimeWindow) includes(at_ns u64) bool {
	uptime_ms := i64(at_ns / 1_000_000)
	return uptime_ms >= window.from_ms && uptime_ms <= window.to_ms
}

fn journal_in_scope(scope string) !diagnosticlog.Journal {
	return if scope == '--system' || (scope == '' && C.getuid() == 0) {
		diagnosticlog.system()!
	} else {
		diagnosticlog.session(os.home_dir())!
	}
}

fn print_boot_inventory(journal diagnosticlog.Journal, options diagnosticlog.ScanOptions) ! {
	inventory := journal.boot_inventory(options)!
	defer { inventory.release() }
	line := json2.encode(inventory)
	defer { unsafe { line.free() } }
	println(line)
}

fn retained_record_limit(value string) ?int {
	count := decimal(value)?
	if count < 1 || count > diagnosticlog.max_tail_records { return none }
	return count
}

fn print_retention_report(args []string) ! {
	if args.len > 1 || (args.len == 1 && args[0] !in ['--system', '--session']) {
		return error('usage: vinix-diagnostics ${retention_usage}')
	}
	scope := if args.len == 1 { args[0] } else { '' }
	journal := journal_in_scope(scope)!
	line := json2.encode(journal.retention()!)
	defer { unsafe { line.free() } }
	println(line)
}

fn view_journal(args []string) ! {
	command := args[0]
	if command == 'retention' { return print_retention_report(args[1..]) }
	if command == 'boot-status' { return print_boot_status(args[1..]) }
	if command == 'compare-boot-status' { return print_boot_status_comparison(args[1..]) }
	if command in [boot_status_history_command, export_boot_status_command]! {
		return print_recent_boot_status(command, args[1..])
	}
	if command !in ['show', 'tail', 'export', 'export-timeline', 'follow', 'boots', 'compare-boots', 'compare-timelines'] {
		return error('unknown diagnostics command. Run vinix-diagnostics --help.')
	}
	compares_boots := command in ['compare-boots', 'compare-timelines']
	timeline_command := command in ['export-timeline', 'compare-timelines']
	compare_previous := compares_boots && args.len > 1 && args[1] == compare_previous_selector
	syntax := match command {
		'tail' { 'tail N' }
		'follow' { 'follow SECONDS' }
		'export-timeline' { timeline_syntax }
		'compare-boots' { if compare_previous { compare_previous_syntax } else { compare_boots_syntax } }
		'compare-timelines' { if compare_previous { compare_previous_timelines_syntax } else { compare_timelines_syntax } }
		else { command }
	}
	supports_boot_selection := command in ['show', 'tail', 'export', 'export-timeline']
	supports_uptime := supports_boot_selection || compares_boots
	base_options := match command {
		'boots', 'compare-boots', 'compare-timelines' { boots_options }
		'follow' { journal_options }
		else { retained_options }
	}
	extra_options := match command {
		'boots' { '' }
		'follow' { follow_replay_option }
		'export' { uptime_options + export_last_option }
		'export-timeline', 'compare-timelines' { timeline_start_option }
		else { uptime_options }
	}
	usage := 'usage: vinix-diagnostics ${syntax} ${base_options}${component_option}${extra_options}'
	mut limit := 0
	mut bucket_ms := i64(0)
	mut option_start := 1
	if command in ['follow', 'tail'] {
		if args.len < 2 {
			return error(usage)
		}
		limit = if command == 'tail' {
			retained_record_limit(args[1]) or {
				return error('diagnostics tail count must be 1 to ${diagnosticlog.max_tail_records}')
			}
		} else {
			decimal(args[1]) or { return error('diagnostics follow duration must be 1 to 30 seconds') }
		}
		option_start++
	} else if compares_boots {
		option_start = if compare_previous { 2 } else { 3 }
		if args.len < option_start {
			return error(usage)
		}
	}
	if timeline_command {
		if args.len < option_start + 2 { return error(usage) }
		bucket_ms = uptime_bound(args[option_start]) or { return error(uptime_error) }
		limit = decimal(args[option_start + 1]) or {
			return error('diagnostics timeline bucket count must be 1 to ${diagnosticlog.max_timeline_buckets}')
		}
		option_start += 2
	}
	mut scope := ''
	mut boot_selector := ''
	mut include_retained := false
	mut selected_boot := ''
	mut kind := ?diagnosticlog.Kind(none)
	mut component := ''
	mut from_ms := ?i64(none)
	mut to_ms := ?i64(none)
	for at := option_start; at < args.len; at++ {
		option := args[at]
		if (supports_boot_selection || command == 'follow') && option == '--current-boot' && boot_selector == '' {
			boot_selector = option
		} else if supports_boot_selection && option == '--previous-boot' && boot_selector == '' {
			boot_selector = option
		} else if command == 'follow' && option == '--include-retained' && !include_retained {
			include_retained = true
		} else if command == 'export' && option == '--last' && limit == 0 && at + 1 < args.len {
			at++
			limit = retained_record_limit(args[at]) or {
				return error('diagnostics export --last count must be 1 to ${diagnosticlog.max_tail_records}')
			}
		} else if supports_boot_selection && option == '--boot-id' && boot_selector == '' && at + 1 < args.len {
			at++
			if !diagnosticlog.valid_boot_id(args[at]) {
				return error('diagnostics --boot-id requires a canonical lowercase boot UUID')
			}
			selected_boot = args[at]
			boot_selector = option
		} else if option in ['--system', '--session'] && scope == '' {
			scope = option
		} else if option == '--kind' && kind == none && at + 1 < args.len {
			at++
			kind = diagnosticlog.kind_named(args[at]) or {
				return error('unknown diagnostics event kind. Run vinix-diagnostics kinds.')
			}
		} else if option == '--component' && component == '' && at + 1 < args.len {
			at++
			component = args[at]
			if !diagnosticlog.valid_component_name(component) {
				return error('invalid diagnostics component filter')
			}
		} else if supports_uptime && option == '--uptime-from-ms' && from_ms == none && at + 1 < args.len {
			at++
			from_ms = uptime_bound(args[at]) or { return error(uptime_error) }
		} else if supports_uptime && !timeline_command && option == '--uptime-to-ms'
			&& to_ms == none && at + 1 < args.len {
			at++
			to_ms = uptime_bound(args[at]) or { return error(uptime_error) }
		} else {
			return error(usage)
		}
	}
	window := diagnosticlog.TimelineWindow{from_ms or { i64(0) }, bucket_ms, limit}
	if timeline_command {
		window.validate()!
		if command == 'export-timeline' && boot_selector == '' { boot_selector = '--current-boot' }
		from_ms = none
	}
	if !compares_boots && boot_selector == '' && (from_ms != none || to_ms != none) {
		return error('diagnostics uptime bounds require --current-boot, --previous-boot or --boot-id')
	}
	journal := journal_in_scope(scope)!
	live_boot := if compare_previous || boot_selector == '--current-boot' || boot_selector == '--previous-boot' {
		diagnosticlog.current_boot_id()!
	} else {
		''
	}
	defer { unsafe { live_boot.free() } }
	options := diagnosticlog.ScanOptions{
		boot_id: if boot_selector == '--current-boot' { live_boot } else { selected_boot }
		previous_to_boot_id: if boot_selector == '--previous-boot' { live_boot } else { '' }
		kind: kind
		component: component
		uptime_from_ms: from_ms
		uptime_to_ms: to_ms
	}
	if command == 'follow' {
		if include_retained {
			journal.follow_retained(limit, show_followed_event, options)!
		} else {
			journal.follow(limit, show_followed_event, options)!
		}
	} else if command == 'tail' {
		journal.tail(limit, show_event, options)!
	} else if command == 'boots' {
		print_boot_inventory(journal, options)!
	} else if command == 'compare-boots' {
		comparison := if compare_previous {
			journal.compare_current_previous_boots(live_boot, options)!
		} else {
			journal.compare_boots(args[1], args[2], options)!
		}
		defer { unsafe { comparison.events.free() } }
		line := json2.encode(comparison)
		defer { unsafe { line.free() } }
		println(line)
	} else if command == 'export' {
		summary := if limit == 0 { journal.summary(options)! } else { journal.summary_recent(limit, options)! }
		defer { unsafe { summary.events.free() } }
		line := json2.encode(summary)
		defer { unsafe { line.free() } }
		println(line)
	} else if command == 'export-timeline' {
		timeline := journal.timeline(window, options)!
		defer { timeline.release() }
		line := json2.encode(timeline)
		defer { unsafe { line.free() } }
		println(line)
	} else if command == 'compare-timelines' {
		comparison := if compare_previous {
			journal.compare_current_previous_timelines(window, live_boot, options)!
		} else {
			journal.compare_timelines(window, args[1], args[2], options)!
		}
		defer { comparison.release() }
		line := json2.encode(comparison)
		defer { unsafe { line.free() } }
		println(line)
	} else {
		journal.scan(show_event, options)!
	}
}

fn run(args []string) ! {
	if os.file_name(os.args[0]) == 'vinix-diagnostics-boot' {
		if args.len == 0 {
			watch_boot()!
			return
		}
		if args == ['--prepare-first-frame'] {
			trialboot.prepare_first_frame()!
			return
		}
	}
	if args.len == 0 || args == ['--help'] || args == ['help'] {
		println(help)
		return
	}
	if args[0] == 'kinds' {
		if args.len != 1 { return error('usage: vinix-diagnostics kinds') }
		$for kind in diagnosticlog.Kind.values {
			println(kind.name)
		}
		return
	}
	if args[0] == 'memory-json' {
		if args.len != 1 { return error('usage: vinix-diagnostics memory-json') }
		line := json2.encode(read_memory_report()!)
		defer { unsafe { line.free() } }
		println(line)
		return
	}
	if args[0] == 'cpu-json' {
		sample := sample_cpu(args[1..])!
		defer { unsafe { sample.cores.free() } }
		line := json2.encode(sample)
		defer { unsafe { line.free() } }
		println(line)
		return
	}
	if args[0] == 'system-io-json' {
		line := json2.encode(sample_system_io(args[1..])!)
		defer { unsafe { line.free() } }
		println(line)
		return
	}
	if args[0] == 'inspect' {
		println(json2.encode(inspect(args[1..])!))
		return
	}
	if args[0] == 'process-threads-json' {
		report := process_threads(args[1..])!
		defer { unsafe { report.threads.free() } }
		line := json2.encode(report)
		defer { release_task_bytes(line.str, u32(line.len)) }
		println(line)
		return
	}
	if args[0] == 'process-cpu-json' || args[0] == 'process-cpu-delta-json' {
		report := if args[0] == 'process-cpu-json' {
			read_process_cpu(args[1..])!
		} else {
			sample_process_cpu(args[1..])!
		}
		line := json2.encode(report)
		defer { unsafe { line.free() } }
		println(line)
		return
	}
	if args[0] == 'process-io-json' {
		line := json2.encode(read_process_io(args[1..])!)
		defer { unsafe { line.free() } }
		println(line)
		return
	}
	if args[0] == 'process-resident-json' {
		line := json2.encode(read_process_resident(args[1..])!)
		defer { unsafe { line.free() } }
		println(line)
		return
	}
	if args[0] == 'process-resident-delta-json' {
		line := json2.encode(sample_process_resident(args[1..])!)
		defer { unsafe { line.free() } }
		println(line)
		return
	}
	if args[0] == 'process-page-faults-json' || args[0] == 'process-page-faults-delta-json' {
		report := if args[0] == 'process-page-faults-json' {
			read_process_page_faults(args[1..])!
		} else {
			sample_process_page_faults(args[1..])!
		}
		line := json2.encode(report)
		defer { unsafe { line.free() } }
		println(line)
		return
	}
	if args[0] == 'process-io-delta-json' {
		line := json2.encode(sample_process_io(args[1..])!)
		defer { unsafe { line.free() } }
		println(line)
		return
	}
	if args[0] == 'process-group-json' {
		report := read_process_group(args[1..])!
		defer { release_task_bytes(report.cgroup.str, u32(report.cgroup.len)) }
		line := json2.encode(report)
		defer { release_task_bytes(line.str, u32(line.len)) }
		println(line)
		return
	}
	if args[0] == 'process-group-placement-json' {
		placement := read_process_group_placement(args[1..])!
		defer { placement.release() }
		line := json2.encode(placement)
		defer { release_task_bytes(line.str, u32(line.len)) }
		println(line)
		return
	}
	if args[0] == 'process-group-memory-json' {
		report := read_process_group_memory(args[1..])!
		defer { release_task_bytes(report.cgroup.str, u32(report.cgroup.len)) }
		line := json2.encode(report)
		defer { release_task_bytes(line.str, u32(line.len)) }
		println(line)
		return
	}
	if args[0] == 'process-group-topology-json' {
		report := read_process_group_topology(args[1..])!
		defer { release_task_bytes(report.cgroup.str, u32(report.cgroup.len)) }
		line := json2.encode(report)
		defer { release_task_bytes(line.str, u32(line.len)) }
		println(line)
		return
	}
	if args[0] == 'process-group-io-limits-json' {
		report := read_process_group_io_limits(args[1..])!
		defer { report.release() }
		line := json2.encode(report)
		defer { release_task_bytes(line.str, u32(line.len)) }
		println(line)
		return
	}
	if args[0] == 'process-group-delta-json' {
		report := sample_process_group_interval(args[1..])!
		defer { release_task_bytes(report.cgroup.str, u32(report.cgroup.len)) }
		line := json2.encode(report)
		defer { release_task_bytes(line.str, u32(line.len)) }
		println(line)
		return
	}
	if args[0] == 'wait-process-group-pressure' {
		report := wait_process_group_pressure(args[1..])!
		defer { release_task_bytes(report.cgroup.str, u32(report.cgroup.len)) }
		line := json2.encode(report)
		defer { release_task_bytes(line.str, u32(line.len)) }
		println(line)
		return
	}
	if args[0] in ['observe-process-group-pressure', 'observe-process-group-pressure-for'] {
		observation := observe_process_group_pressure(args[1..], args[0] == 'observe-process-group-pressure-for')!
		defer { observation.release() }
		line := json2.encode(observation)
		defer { release_task_bytes(line.str, u32(line.len)) }
		println(line)
		return
	}
	if args[0] == 'export-process-group-pressure' {
		counts := export_process_group_pressure(args[1..])!
		line := json2.encode(counts)
		defer { release_task_bytes(line.str, u32(line.len)) }
		println(line)
		return
	}
	if args[0] == 'observe' {
		observation := observe(args[1..])!
		defer { observation.release() }
		line := json2.encode(observation)
		defer { release_task_bytes(line.str, uint(line.len)) }
		println(line)
		return
	}
	if args[0] == 'observe-summary' {
		summary := observe_summary(args[1..])!
		line := json2.encode(summary)
		defer { unsafe { line.free() } }
		println(line)
		return
	}
	if args[0] == 'observe-threads-summary' {
		summary := observe_threads_summary(args[1..])!
		line := json2.encode(summary)
		defer { unsafe { line.free() } }
		println(line)
		return
	}
	if args[0] == 'stack' {
		line := stack_report(args[1..])!
		defer { release_task_bytes(line.str, uint(line.len)) }
		println(line)
		return
	}
	if args[0] == 'failures' {
		if args.len != 1 { return error('usage: vinix-diagnostics failures') }
		println(json2.encode(recent_failures()!))
		return
	}
	if args[0] == 'process-exits-json' {
		report := read_process_exits(args[1..])!
		defer { report.release() }
		line := json2.encode(report)
		defer { release_task_bytes(line.str, u32(line.len)) }
		println(line)
		return
	}
	if args[0] == 'export-process-exits' {
		line := json2.encode(export_process_exits(args[1..])!)
		defer { unsafe { line.free() } }
		println(line)
		return
	}
	if args[0] == 'export-failures' {
		summary := summarize_failures(args[1..])!
		defer { unsafe { summary.signal_deaths.free() } }
		line := json2.encode(summary)
		defer { unsafe { line.free() } }
		println(line)
		return
	}
	if args[0] == 'crashes' {
		if args.len != 1 { return error('usage: vinix-diagnostics crashes') }
		line := crash_report()!
		defer { release_task_bytes(line.str, uint(line.len)) }
		println(line)
		return
	}
	if args[0] == 'export-crashes' {
		summary := summarize_crashes(args[1..])!
		defer { unsafe { summary.signals.free() } }
		line := json2.encode(summary)
		defer { unsafe { line.free() } }
		println(line)
		return
	}
	if args[0] == 'installed-ready' {
		if args.len != 2 { return error('usage: vinix-diagnostics installed-ready CHALLENGE') }
		println(trialboot.collect_published_installed_ready(args[1])!.encode())
		return
	}
	view_journal(args)!
}

fn main() {
	run(os.args[1..]) or {
		eprintln('vinix-diagnostics: ${err.msg()}')
		if os.args.len == 3 && os.args[1] == 'installed-ready' && err.code() == trialboot.first_frame_pending_exit {
			exit(trialboot.first_frame_pending_exit)
		}
		exit(1)
	}
}
