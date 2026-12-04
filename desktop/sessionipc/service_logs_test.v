// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module sessionipc

import desktop.sessioncore

fn test_service_log_report_parses_only_bounded_escaped_payloads() ! {
	header := sessioncore.service_log_report_header
	body := sessioncore.service_log_omitted + 'value: \\x1b\tkeep\n'
	assert parse_service_log_report(header + '0\n' + body)! == ServiceLogReport{ text: body }
	assert parse_service_log_report(header + '1\n' + body)! == ServiceLogReport{ truncated: true, text: body }
	assert parse_service_log_report(header + '0\n')! == ServiceLogReport{}
	for invalid in [sessioncore.service_log_header + '0\ntext', header, header + '2\n',
		header + '0 text', header + '0\n\x1b[0m', header + '0\n\xff',
		header + '0\n' + 'x'.repeat(sessioncore.service_log_bytes * 4 + 1)] {
		if _ := parse_service_log_report(invalid) {
			assert false, 'accepted malformed service log report'
		}
	}
}

fn test_service_log_counts_rejects_text_and_impossible_counts() ! {
	header := sessioncore.service_log_counts_header
	assert parse_service_log_counts(header + '0\t0\n', 1)! == ServiceLogCounts{}
	assert parse_service_log_counts(header + '1\t200\n', 200)! == ServiceLogCounts{lines: 200, truncated: true}
	for invalid in ['1\t0\n', '0\t-0\n', '0\t01\n', '2\t1\n', '0\t201\n', '0\t1',
		'0\t1\nx', '0\t1\t\n', '0\t\n', '0\t3\n']! {
		if _ := parse_service_log_counts(header + invalid, 2) {
			assert false, 'accepted malformed service log counts'
		}
	}
}
