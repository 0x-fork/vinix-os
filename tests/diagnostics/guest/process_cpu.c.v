// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import json2
import os
import time

struct GuestProcessCpu {
	version    int @[required]
	pid        int @[required]
	user_ns    u64 @[required]
	system_ns  u64 @[required]
	elapsed_ms ?u64
}

fn run_process_cpu_workload() ! {
	started := time.sys_mono_now()
	mut bits := u64(C.getpid())
	for time.sys_mono_now() - started < u64(180 * time.millisecond) {
		for _ in 0 .. 65536 {
			bits ^= bits << 13
			bits ^= bits >> 7
			bits ^= bits << 17
		}
	}
	if bits == 0 { return error('user CPU workload produced zero') }
	for _ in 0 .. 160_000 { unsafe { C.syscall(i64(C.SYS_getpid)) } }
}

fn kernel_process_cpu(pid int) ![2]u64 {
	stat := kernel_process_stat(pid)!
	command_end := stat.last_index(') ') or { return error('missing procfs command delimiter') }
	fields := stat[command_end + 2..].split(' ')
	if fields.len <= 12 { return error('missing procfs CPU time fields') }
	return [fields[11].u64() * 10_000_000, fields[12].u64() * 10_000_000]!
}

fn decode_process_cpu(result os.Result, pid int) !GuestProcessCpu {
	if result.exit_code != 0 { return error('process CPU command failed: ${result.output}') }
	report := json2.decode[GuestProcessCpu](result.output, strict: true)!
	if report.version != 1 || report.pid != pid {
		return error('unexpected process CPU report: ${result.output}')
	}
	return report
}

fn inspect_worker_cpu(pid int, gate int, ready int) ! {
	before := kernel_process_cpu(pid)!
	args := ['process-cpu-json', pid.str()]
	direct := run(program, args)
	alias := run(admin_program, ['diagnostics', ...args])
	view := decode_process_cpu(direct, pid)!
	if alias != direct || view.elapsed_ms != none || view.user_ns != before[0] || view.system_ns != before[1] {
		return error('cumulative process CPU time disagreed with procfs')
	}
	mut sampler := start_observer(['process-cpu-delta-json', pid.str(), '3'])
	defer { close_observer(mut sampler) }
	wait_for_diagnostics_sleep(mut sampler)!
	release_wait(gate, `c`)!
	awaiting_tid(ready)!
	require_wait_report(program, pid, pid, 1, ['inspect', pid.str()])!
	sampler.wait()
	result := os.Result{exit_code: sampler.code, output: sampler.stdout_slurp() + sampler.stderr_slurp()}
	delta := decode_process_cpu(result, pid)!
	after := kernel_process_cpu(pid)!
	if (delta.elapsed_ms or { u64(0) }) < 2900 || after[0] <= before[0] || after[1] <= before[1]
		|| delta.user_ns != after[0] - before[0] || delta.system_ns != after[1] - before[1] {
		return error('process CPU interval did not match the workload: ${result.output}')
	}
	idle := decode_process_cpu(run(admin_program, ['diagnostics', 'process-cpu-delta-json',
		pid.str(), '1']), pid)!
	if idle.user_ns != 0 || idle.system_ns != 0 || (idle.elapsed_ms or { u64(0) }) < 900 {
		return error('idle CPU interval did not preserve zeroes')
	}
}
