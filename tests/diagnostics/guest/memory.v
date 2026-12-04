// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import json2
import os

struct ObservedMemory {
	version         int          @[required]
	total_bytes     u64          @[required]
	free_bytes      u64          @[required]
	available_bytes u64          @[required]
	cached_bytes    u64          @[required]
	slab_bytes      u64          @[required]
	pressure        string       @[required]
	swap            ObservedSwap @[required]
}

struct ObservedSwap {
	total_bytes        u64 @[required]
	free_bytes         u64 @[required]
	compressed_bytes   u64 @[required]
	uncompressed_bytes u64 @[required]
	pageouts           u64 @[required]
	refaults           u64 @[required]
	io_errors          u64 @[required]
}

fn check_memory_commands() ! {
	data := os.read_file('/proc/meminfo')!
	mut counters := map[string]u64{}
	for line in data.split_into_lines() {
		fields := line.fields()
		if fields.len >= 2 { counters[fields[0]] = fields[1].u64() }
	}
	check_memory_counters(run(program, ['memory-json']), counters)!
	check_memory_counters(run(admin_program, ['diagnostics', 'memory-json']), counters)!
	for result in [run(program, ['memory-json', '/tmp/meminfo']),
		run(admin_program, ['diagnostics', 'memory-json', '/tmp/meminfo'])] {
		if result.exit_code == 0 || result.output.contains('{') {
			return error('memory diagnostics accepted a path override')
		}
	}
	help := run(admin_program, ['help', 'diagnostics'])
	direct := run(program, ['--help'])
	if help.exit_code != 0 || direct.exit_code != 0 || !help.output.contains('diagnostics memory-json')
		|| !direct.output.contains('vinix-diagnostics memory-json') {
		return error('help omitted memory diagnostics')
	}
}

fn check_memory_counters(result os.Result, kernel map[string]u64) ! {
	if result.exit_code != 0 { return error('could not read memory counters: ${result.output}') }
	reading := json2.decode[ObservedMemory](result.output, strict: true)!
	if reading.version != 1 || reading.total_bytes == 0 || reading.total_bytes != kernel['MemTotal:'] * 1024
		|| reading.free_bytes > reading.total_bytes || reading.available_bytes > reading.total_bytes
		|| reading.pressure !in ['normal', 'high', 'critical']
		|| reading.swap.total_bytes != kernel['SwapTotal:'] * 1024
		|| reading.swap.free_bytes != kernel['SwapFree:'] * 1024
		|| reading.swap.compressed_bytes != kernel['Zswap:'] * 1024
		|| reading.swap.uncompressed_bytes != kernel['Zswapped:'] * 1024
		|| reading.swap.pageouts != kernel['VinixPageouts:'] || reading.swap.refaults != kernel['VinixRefaults:']
		|| reading.swap.io_errors != kernel['VinixSwapErrors:'] {
		return error('memory report does not match live counters: ${result.output}')
	}
}

fn test_memory_report_guest() ! {
	check_memory_commands()!
	child := C.fork()
	if child == 0 {
		if C.setgid(1000) != 0 || C.setuid(1000) != 0 || C.geteuid() != 1000 {
			C._exit(1)
			return
		}
		check_memory_commands() or {
			report(err.msg())
			C._exit(1)
			return
		}
		C._exit(0)
		return
	}
	mut status := 0
	if child < 0 || C.waitpid(child, &status, 0) != child || status != 0 {
		return error('ordinary account memory checks failed')
	}
	report('HWTEST MEMORY REPORT PASS live meminfo counters, command help and caller credentials')
}
