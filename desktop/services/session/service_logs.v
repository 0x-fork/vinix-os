// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.sessionipc
import json2

struct ServiceLogJson {
	version         int = 1
	service         string
	requested_lines int
	truncated       bool
	text            string
}

struct ServiceLogCountsJson {
	version         int = 1
	requested_lines int
	lines           int
	truncated       bool
}

fn service_logs_json(name string, lines int) !string {
	report := sessionipc.service_log_report(name, lines)!
	defer {
		unsafe { report.text.free() }
	}
	return json2.encode(ServiceLogJson{
		service:         name
		requested_lines: lines
		truncated:       report.truncated
		text:            report.text
	})
}

fn service_log_counts_json(name string, lines int) !string {
	counts := sessionipc.service_log_counts(name, lines)!
	return json2.encode(ServiceLogCountsJson{
		requested_lines: lines
		lines:           counts.lines
		truncated:       counts.truncated
	})
}

fn print_service_logs(name string, lines int, option string) ! {
	log := match option {
		'--service-logs-json' { service_logs_json(name, lines)! }
		'--service-export-log-counts' { service_log_counts_json(name, lines)! }
		else { sessionipc.service_logs(name, lines)! }
	}
	defer {
		unsafe { log.free() }
	}
	if option == '--service-logs' {
		print(log)
	} else {
		println(log)
	}
}
