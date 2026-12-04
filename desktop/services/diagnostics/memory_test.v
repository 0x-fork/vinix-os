// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import json2

fn test_memory_report_uses_bytes_and_keeps_swap_event_counts() ! {
	data := 'MemTotal: 2048 kB\nMemFree:\t64 kB\nMemAvailable: 1512 kB\nCached: 1250 kB\n' +
		'Slab: 256 kB\nSwapTotal: 512 kB\nSwapFree: 300 kB\nZswap: 8 kB\nZswapped: 20 kB\n' +
		'VinixPageouts: 12\nVinixRefaults: 7\nVinixSwapErrors: 0\nVinixMemoryPressure: 1\nOther: ignored\n'
	snapshot := memory_report(data)!
	assert json2.encode(snapshot) == '{"version":1,"total_bytes":2097152,"free_bytes":65536,"available_bytes":1548288,"cached_bytes":1280000,"slab_bytes":262144,"pressure":"high","swap":{"total_bytes":524288,"free_bytes":307200,"compressed_bytes":8192,"uncompressed_bytes":20480,"pageouts":12,"refaults":7,"io_errors":0}}'
}

fn test_memory_report_distinguishes_an_omitted_metric_from_zero() ! {
	base := 'MemTotal: 1 kB\nMemFree: 0 kB\n'
	assert json2.encode(memory_report(base)!) == '{"version":1,"total_bytes":1024,"free_bytes":0}'
	zero := memory_report(base + 'MemAvailable: 0 kB\nSwapTotal: 0 kB\nSwapFree: 0 kB\nVinixMemoryPressure: 0\n')!
	assert json2.encode(zero) == '{"version":1,"total_bytes":1024,"free_bytes":0,"available_bytes":0,"pressure":"normal","swap":{"total_bytes":0,"free_bytes":0}}'
	assert (memory_report(base + 'VinixMemoryPressure: 2\n')!.pressure or { '' }) == 'critical'
	assert memory_report(base + 'VinixMemoryPressure: 3\n')!.pressure == none
}

fn test_memory_report_refuses_partial_malformed_and_overflowing_inputs() {
	base := 'MemTotal: 16 kB\nMemFree: 4 kB\n'
	for data in ['', 'MemTotal: 16 kB\n', 'MemTotal: 0 kB\nMemFree: 0 kB\n',
		'MemTotal: 16 kB\nMemFree: 20 kB\n', base + 'MemAvailable: 17 kB\n', base + 'MemFree: 0 kB\n',
		base + 'SwapTotal: 9 kB\n', base + 'SwapFree: 2 kB\n',
		base + 'SwapTotal: 9 kB\nSwapFree: 10 kB\n', base + 'Cached: 18014398509481984 kB\n',
		base + 'Cached: 1 MB\n', base + 'Cached: 1kB\n', base + 'VinixMemoryPressure: 1 kB\n',
		base + 'VinixMemoryPressure: 18446744073709551616\n', base + 'Slab: 0 kB',
		base + 'x'.repeat(meminfo_limit) + '\n'] {
		if _ := memory_report(data) {
			assert false, 'accepted malformed memory snapshot'
		}
	}
}
