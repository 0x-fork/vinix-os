// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.activityhistory
import time

const cpu_stat_limit = 64 * 1024
const cpu_sample_syntax = 'cpu-json SECONDS'

struct CoreReading {
	cpu     int
	counter activityhistory.CpuCounter
}

struct CpuSample {
mut:
	aggregate activityhistory.CpuCounter
	cores     []CoreReading
}

struct CoreUsage {
	cpu          int
	busy_percent ?f64
}

struct CpuReport {
	version      int = 1
	elapsed_ms   u64
	busy_percent ?f64
	cores        []CoreUsage
}

fn parse_cpu_sample(data string) !CpuSample {
	if data.len > cpu_stat_limit || !data.ends_with('\n') {
		return error('incomplete or oversized CPU snapshot')
	}
	mut sample := CpuSample{ cores: []CoreReading{cap: 64} }
	unsafe { sample.cores.flags |= .noslices }
	mut complete := false
	defer { if !complete { unsafe { sample.cores.free() } } }
	mut start := 0
	mut last_cpu := -1
	for end, ch in data {
		if ch != `\n` { continue }
		line := unsafe { tos(data.str + start, end - start) }
		start = end + 1
		if !line.starts_with('cpu') { continue }
		cpu, counter := activityhistory.cpu_stat_row(line) or { return error('invalid CPU counter row') }
		if !counter.valid { return error('invalid CPU counters') }
		if cpu == -1 {
			if sample.aggregate.valid { return error('duplicate aggregate CPU counter') }
			sample.aggregate = counter
		} else {
			if cpu <= last_cpu { return error('duplicate or unordered CPU counter') }
			sample.cores << CoreReading{cpu, counter}
			last_cpu = cpu
		}
	}
	if !sample.aggregate.valid { return error('aggregate CPU counters are unavailable') }
	complete = true
	return sample
}

fn read_cpu_sample() !CpuSample {
	mut data := [cpu_stat_limit + 1]u8{}
	length := read_proc_snapshot('/proc/stat', &data[0], data.len)!
	return parse_cpu_sample(unsafe { tos(&data[0], length) })
}

fn measured_cpu_usage(before &CpuSample, after &CpuSample, elapsed_ms u64) CpuReport {
	mut previous := 0
	mut same_cpus := before.cores.len == after.cores.len
	mut cores := []CoreUsage{cap: after.cores.len}
	for index, core in after.cores {
		if same_cpus && before.cores[index].cpu != core.cpu { same_cpus = false }
		for previous < before.cores.len && before.cores[previous].cpu < core.cpu { previous++ }
		usage := if previous < before.cores.len && before.cores[previous].cpu == core.cpu {
			activityhistory.cpu_percent(core.counter, before.cores[previous].counter)
		} else {
			none
		}
		cores << CoreUsage{core.cpu, usage}
	}
	return CpuReport{
		elapsed_ms:   elapsed_ms
		busy_percent: if same_cpus {
			activityhistory.cpu_percent(after.aggregate, before.aggregate)
		} else {
			none
		}
		cores:        cores
	}
}

fn sample_cpu(args []string) !CpuReport {
	if args.len != 1 { return error('usage: vinix-diagnostics ${cpu_sample_syntax}') }
	seconds := decimal(args[0]) or { return error('CPU sampling duration must be 1 to 10 seconds') }
	if seconds < 1 || seconds > 10 { return error('CPU sampling duration must be 1 to 10 seconds') }
	before := read_cpu_sample()!
	defer { unsafe { before.cores.free() } }
	start := time.sys_mono_now()
	time.sleep(seconds * time.second)
	after := read_cpu_sample()!
	defer { unsafe { after.cores.free() } }
	end := time.sys_mono_now()
	if end <= start { return error('CPU sampling clock did not advance') }
	return measured_cpu_usage(&before, &after, (end - start) / u64(time.millisecond))
}
