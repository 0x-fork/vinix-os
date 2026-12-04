// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import json2
import os

#include <sys/mman.h>

const resident_fixture_pages = 64

struct GuestResidentMemory {
	version        int @[required]
	pid            int @[required]
	resident_bytes u64 @[required]
}

struct GuestResidentDelta {
	version               int @[required]
	pid                   int @[required]
	resident_bytes_before u64 @[required]
	resident_bytes_after  u64 @[required]
	resident_bytes_delta  i64 @[required]
	elapsed_ms            u64 @[required]
}

fn run_resident_workload(reader Reader) !int {
	length := uint(C.getpagesize() * resident_fixture_pages)
	memory := C.mmap(unsafe { nil }, length, C.PROT_READ | C.PROT_WRITE,
		C.MAP_PRIVATE | C.MAP_ANONYMOUS, -1, 0)
	if memory == unsafe { voidptr(-1) } { return error('could not map resident memory fixture') }
	unsafe { C.memset(memory, 0x53, length) }
	command := observed_wait(reader)
	if C.munmap(memory, length) != 0 || command != `r` {
		return error('could not release resident memory fixture')
	}
	return observed_wait(reader)
}

fn kernel_resident_bytes(pid int) !u64 {
	text := kernel_process_stat(pid)!
	command_end := text.last_index(') ') or { return error('missing procfs command delimiter') }
	fields := text[command_end + 2..].split(' ')
	if fields.len <= 21 { return error('missing procfs resident memory field') }
	return fields[21].trim_space().u64() * u64(C.getpagesize())
}

fn decode_resident_memory(result os.Result, pid int) !GuestResidentMemory {
	if result.exit_code != 0 { return error('resident memory command failed: ${result.output}') }
	report := json2.decode[GuestResidentMemory](result.output, strict: true)!
	if report.version != 1 || report.pid != pid { return error('unexpected resident memory identity') }
	return report
}

fn check_resident_interval(result os.Result, pid int, before u64, after u64, minimum_ms u64) ! {
	if result.exit_code != 0 { return error('resident memory interval failed: ${result.output}') }
	report := json2.decode[GuestResidentDelta](result.output, strict: true)!
	if report.version != 1 || report.pid != pid || report.elapsed_ms < minimum_ms
		|| report.resident_bytes_before != before || report.resident_bytes_after != after
		|| report.resident_bytes_delta != i64(after) - i64(before) {
		return error('resident memory interval disagreed with procfs: ${result.output}')
	}
}

fn sample_resident_workload(pid int, gate int, ready int, command u8, before u64) !u64 {
	mut sampler := start_observer(['process-resident-delta-json', pid.str(), '2'])
	defer { close_observer(mut sampler) }
	wait_for_diagnostics_sleep(mut sampler)!
	release_wait(gate, command)!
	if awaiting_tid(ready)! != pid { return error('resident memory fixture reported a different PID') }
	require_wait_report(program, pid, pid, 1, ['inspect', pid.str()])!
	sampler.wait()
	after := kernel_resident_bytes(pid)!
	check_resident_interval(os.Result{exit_code: sampler.code, output: sampler.stdout_slurp() + sampler.stderr_slurp()},
		pid, before, after, 1900)!
	return after
}

fn inspect_worker_resident(pid int, gate int, ready int) ! {
	before := kernel_resident_bytes(pid)!
	args := ['process-resident-json', pid.str()]
	direct := run(program, args)
	alias := run(admin_program, ['diagnostics', ...args])
	if decode_resident_memory(direct, pid)!.resident_bytes != before || alias != direct {
		return error('resident memory snapshot disagreed with procfs or the admin alias')
	}
	allocated := sample_resident_workload(pid, gate, ready, `m`, before)!
	released := sample_resident_workload(pid, gate, ready, `r`, allocated)!
	length := u64(C.getpagesize() * resident_fixture_pages)
	if allocated < before || allocated - before < length || released > allocated
		|| allocated - released != length {
		return error('resident memory growth and release did not match anonymous mappings')
	}
	idle := run(admin_program, ['diagnostics', 'process-resident-delta-json', pid.str(), '1'])
	check_resident_interval(idle, pid, released, released, 900)!
}
