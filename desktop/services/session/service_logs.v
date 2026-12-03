// SPDX-License-Identifier: GPL-2.0-or-later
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

fn print_service_logs(name string, lines int, structured bool) ! {
	log := if structured {
		service_logs_json(name, lines)!
	} else {
		sessionipc.service_logs(name, lines)!
	}
	defer {
		unsafe { log.free() }
	}
	if structured {
		println(log)
	} else {
		print(log)
	}
}
