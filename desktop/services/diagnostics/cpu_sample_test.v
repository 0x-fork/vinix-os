// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import json2

fn test_cpu_sample_uses_busy_deltas_and_preserves_sparse_ids() ! {
	before := parse_cpu_sample('cpu 12 0 8 40 0 0 0 0\ncpu0 8 0 2 20\ncpu19 5 0 6 20\ncpu71 4 0 6 20\nintr 5000\n')!
	defer { unsafe { before.cores.free() } }
	after := parse_cpu_sample('cpu 22 0 18 80 20 0 0 0 8 4\ncpu0 8 0 2 40\ncpu19 5 0 6 20\ncpu71 14 0 16 40\n')!
	defer { unsafe { after.cores.free() } }
	report := measured_cpu_usage(&before, &after, 1200)
	defer { unsafe { report.cores.free() } }
	assert json2.encode(report) == '{"version":1,"elapsed_ms":1200,"busy_percent":25,"cores":[{"cpu":0,"busy_percent":0},{"cpu":19},{"cpu":71,"busy_percent":50}]}'
}

fn test_cpu_sample_omits_restarted_stalled_or_removed_counters() ! {
	before := parse_cpu_sample('cpu 15 0 20 50\ncpu0 7 0 10 20\ncpu2 8 0 10 30\ncpu7 1 0 2 3\n')!
	defer { unsafe { before.cores.free() } }
	after := parse_cpu_sample('cpu 10 0 5 24\ncpu0 7 0 10 20\ncpu2 2 0 3 4\n')!
	defer { unsafe { after.cores.free() } }
	report := measured_cpu_usage(&before, &after, 1000)
	defer { unsafe { report.cores.free() } }
	assert json2.encode(report) == '{"version":1,"elapsed_ms":1000,"cores":[{"cpu":0},{"cpu":2}]}'
}

fn test_cpu_sample_omits_a_changed_topology_aggregate() ! {
	before := parse_cpu_sample('cpu 10 0 10 30\ncpu0 10 0 10 30\ncpu1 0 0 0 0\n')!
	defer { unsafe { before.cores.free() } }
	after := parse_cpu_sample('cpu 20 0 10 50\ncpu0 15 0 10 45\ncpu3 5 0 0 5\n')!
	defer { unsafe { after.cores.free() } }
	report := measured_cpu_usage(&before, &after, 1000)
	defer { unsafe { report.cores.free() } }
	assert json2.encode(report) == '{"version":1,"elapsed_ms":1000,"cores":[{"cpu":0,"busy_percent":25},{"cpu":3}]}'
}

fn test_cpu_sample_refuses_bad_input_and_unbounded_requests() {
	for data in ['', 'cpu 1 2 3 4', 'cpu0 1 2 3 4\n', 'cpu 1 2 3 4\ncpu 2 2 3 4\n',
		'cpu 1 2 3 4\ncpu4 1 2 3 4\ncpu4 1 2 3 4\n', 'cpu 1 2 3 4\ncpu3 1 2 x 4\n',
		'cpu 18446744073709551615 1 0 0\n', 'cpu 1 2 3 4\n' + 'x'.repeat(cpu_stat_limit) + '\n'] {
		if _ := parse_cpu_sample(data) {
			assert false, 'accepted invalid CPU counters'
		}
	}
	for args in [[]string{}, ['0'], ['11'], ['-1'], ['abc'], ['1', '/tmp/stat']] {
		if _ := sample_cpu(args) {
			assert false, 'accepted an invalid CPU sampling request'
		}
	}
}
