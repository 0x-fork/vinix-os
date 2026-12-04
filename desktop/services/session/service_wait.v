// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.sessioncore
import desktop.sessionipc
import json2
import time

const service_wait_seconds = 30
const service_poll_ms = i64(100)
const service_wait_timeout_status = 75

struct ServiceWaitReport {
	version      int = 1
	target_state string
	matched      bool
	elapsed_ms   i64
	service      ServiceStatusRow
}

fn service_wait_row(reply string, name string) !ServiceStatusRow {
	mut rows := []ServiceStatusRow{cap: sessioncore.max_services}
	defer { unsafe { rows.free() } }
	parse_service_status(reply, false, mut rows)!
	for row in rows {
		if row.name == name {
			return row
		}
	}
	return error('unknown supervised service')
}

fn print_service_wait(name string, target string, seconds i64) !bool {
	if !sessioncore.identifier(name) {
		return error('expected a service name')
	}
	if !valid_service_state(target) {
		return error('expected stopped, starting, running, stopping, backoff or failed')
	}
	started := sessionipc.monotonic_millis()
	if started <= 0 {
		return error('service wait monotonic clock is unavailable')
	}
	deadline := started + seconds * 1000
	for {
		reply := sessionipc.service_status()!
		defer { unsafe { reply.free() } }
		row := service_wait_row(reply, name)!
		mut now := sessionipc.monotonic_millis()
		if now < started {
			return error('service wait monotonic clock went backwards')
		}
		matched := row.state == target && now <= deadline
		if !matched && now < deadline {
			remaining := deadline - now
			pause := if remaining < service_poll_ms { remaining } else { service_poll_ms }
			time.sleep(pause * time.millisecond)
			woke := sessionipc.monotonic_millis()
			if woke < now {
				return error('service wait monotonic clock went backwards')
			}
			now = woke
			if now < deadline {
				continue
			}
		}
		line := json2.encode(ServiceWaitReport{
			target_state: target
			matched:      matched
			elapsed_ms:   now - started
			service:      row
		})
		defer { unsafe { line.free() } }
		println(line)
		return matched
	}
}
