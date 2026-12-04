// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import json2
import os
import time

#include <signal.h>
#include <sys/syscall.h>

struct ObservedCpuReport {
	version      int @[required]
	elapsed_ms   u64 @[required]
	busy_percent ?f64
	cores        []ObservedCpuCore @[required]
}

struct ObservedCpuCore {
	cpu          int @[required]
	busy_percent ?f64
}

fn published_cpu_ids() ![]int {
	mut ids := []int{}
	for line in os.read_lines('/proc/stat')! {
		fields := line.fields()
		if fields.len == 0 || !fields[0].starts_with('cpu') || fields[0] == 'cpu' { continue }
		label := fields[0]
		ids << label[3..].int()
	}
	return ids
}

fn check_cpu_report(result os.Result, ids []int) ! {
	if result.exit_code != 0 { return error('live CPU diagnostics failed: ${result.output}') }
	report := json2.decode[ObservedCpuReport](result.output, strict: true)!
	busy := report.busy_percent or { return error('aggregate CPU usage was unavailable') }
	if report.version != 1 || report.elapsed_ms < 950 || busy <= 0 || busy > 100
		|| report.cores.map(it.cpu) != ids {
		return error('invalid live CPU report: ${result.output}')
	}
	for core in report.cores {
		if percent := core.busy_percent {
			if percent < 0 || percent > 100 { return error('invalid per-CPU percentage') }
		}
	}
	if (report.cores[0].busy_percent or { 0.0 }) < 20 {
		return error('CPU 0 did not show its pinned worker: ${result.output}')
	}
}

fn check_cpu_commands() ! {
	mut ready := [2]i32{}
	if C.pipe(&ready[0]) != 0 { return error('cannot create CPU worker pipe') }
	worker := C.fork()
	if worker == 0 {
		C.close(ready[0])
		mask := u64(1)
		if unsafe { C.syscall(i64(C.SYS_sched_setaffinity), i32(0), usize(sizeof(u64)), &mask) } != 0 {
			C._exit(1)
			return
		}
		C.write(ready[1], c'1', 1)
		C.close(ready[1])
		start := time.sys_mono_now()
		for time.sys_mono_now() - start < u64(30 * time.second) {
		}
		C._exit(0)
		return
	}
	C.close(ready[1])
	defer { C.close(ready[0]) }
	if worker < 0 { return error('cannot start CPU worker') }
	defer {
		C.kill(worker, C.SIGTERM)
		mut status := 0
		C.waitpid(worker, &status, 0)
	}
	mut marker := u8(0)
	if C.read(ready[0], &marker, 1) != 1 || marker != `1` {
		return error('could not pin the CPU worker')
	}
	ids := published_cpu_ids()!
	if ids.len == 0 || ids[0] != 0 { return error('CPU 0 not present in /proc/stat') }
	check_cpu_report(run(program, ['cpu-json', '1']), ids)!
	check_cpu_report(run(admin_program, ['diagnostics', 'cpu-json', '1']), ids)!
	for result in [run(program, ['cpu-json', '0']),
		run(admin_program, ['diagnostics', 'cpu-json', '1', '/tmp/stat'])] {
		if result.exit_code == 0 || result.output.contains('{') {
			return error('accepted invalid CPU arguments')
		}
	}
	help := run(admin_program, ['help', 'diagnostics'])
	if help.exit_code != 0 || !help.output.contains('diagnostics cpu-json SECONDS') {
		return error('administrative help omitted CPU diagnostics')
	}
}

fn test_cpu_report_guest() ! {
	check_cpu_commands()!
	child := C.fork()
	if child == 0 {
		if C.setgid(1000) != 0 || C.setuid(1000) != 0 || C.geteuid() != 1000 {
			C._exit(1)
			return
		}
		check_cpu_commands() or {
			report(err.msg())
			C._exit(1)
			return
		}
		C._exit(0)
		return
	}
	mut status := 0
	if child < 0 || C.waitpid(child, &status, 0) != child || status != 0 {
		return error('ordinary account CPU checks failed')
	}
	report('HWTEST CPU REPORT PASS pinned load, kernel CPU IDs and caller credentials')
}
