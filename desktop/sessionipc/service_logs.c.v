// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module sessionipc

import desktop.sessioncore
import desktop.sessionruntime

fn service_inspection_connection() !int {
	directory := session_runtime_directory()
	defer { unsafe { directory.free() } }
	if !sessionruntime.existing_private_directory(directory) {
		return error('session services unavailable')
	}
	fd := session_connect_at(directory) or { return error('session services unavailable') }
	peer := session_peer(fd) or {
		desktop_close(fd)
		return error('cannot authenticate the session broker')
	}
	if peer.pid <= 0 {
		desktop_close(fd)
		return error('cannot authenticate the session broker')
	}
	return fd
}

fn request_service_status(request string) !string {
	fd := service_inspection_connection()!
	defer { desktop_close(fd) }
	if !session_send_message(fd, request) { return error('could not request service status') }
	return session_receive_timeout(fd, 300)
}

pub fn service_status() !string {
	return request_service_status('service.status')
}

pub fn service_status_detail() !string {
	args := [sessioncore.service_status_detail_mode]
	defer { unsafe { (&array(&args)).free() } }
	request := session_command('service.status', args)
	defer { unsafe { request.free() } }
	return request_service_status(request)
}

pub fn service_dependencies(name string) !string {
	if !sessioncore.identifier(name) { return error('expected a service name') }
	args := [name]
	defer { unsafe { (&array(&args)).free() } }
	request := session_command('service.dependencies', args)
	defer { unsafe { request.free() } }
	return request_service_status(request)
}

fn request_service_log(name string, lines int, format string) !string {
	if !sessioncore.identifier(name) || lines < 1 || lines > sessioncore.service_log_lines {
		return error('expected a service name and 1 to 200 lines')
	}
	fd := service_inspection_connection()!
	defer { desktop_close(fd) }
	count := lines.str()
	defer { unsafe { count.free() } }
	args := if format == '' { [name, count] } else { [name, count, format] }
	defer { unsafe { (&array(&args)).free() } }
	request := session_command('service.logs', args)
	defer { unsafe { request.free() } }
	if !session_send_message(fd, request) { return error('could not request the service log') }
	return session_receive_timeout(fd, 300)
}

fn service_log_body(reply string, offset int) !string {
	for i in offset .. reply.len {
		if !sessioncore.service_log_printable(reply[i]) {
			return error('invalid service log reply')
		}
	}
	return unsafe { tos(&reply.str[offset], reply.len - offset).clone() }
}

pub fn service_logs(name string, lines int) !string {
	reply := request_service_log(name, lines, '')!
	defer { unsafe { reply.free() } }
	header := sessioncore.service_log_header
	if !reply.starts_with(header) || reply.len > header.len + sessioncore.service_log_omitted.len
		+ sessioncore.service_log_bytes * 4 {
		return error('service log unavailable or rejected by the session broker')
	}
	return service_log_body(reply, header.len)
}

pub struct ServiceLogReport {
pub:
	truncated bool
	text      string
}

fn parse_service_log_report(reply string) !ServiceLogReport {
	header := sessioncore.service_log_report_header
	if !reply.starts_with(header) || reply.len < header.len + 2
		|| reply.len > header.len + 2 + sessioncore.service_log_bytes * 4 {
		return error('service log report unavailable or rejected by the session broker')
	}
	if reply[header.len] !in [`0`, `1`] || reply[header.len + 1] != `\n` {
		return error('invalid service log report metadata')
	}
	return ServiceLogReport{
		truncated: reply[header.len] == `1`
		text:      service_log_body(reply, header.len + 2)!
	}
}

pub fn service_log_report(name string, lines int) !ServiceLogReport {
	reply := request_service_log(name, lines, sessioncore.service_log_report_format)!
	defer { unsafe { reply.free() } }
	return parse_service_log_report(reply)
}

pub struct ServiceLogCounts {
pub:
	lines     int
	truncated bool
}

fn parse_service_log_counts(reply string, requested int) !ServiceLogCounts {
	header := sessioncore.service_log_counts_header
	start := header.len + 2
	if !reply.starts_with(header) || reply.len < start + 2 || reply.len > start + 4 {
		return error('service log counts unavailable or rejected by the session broker')
	}
	flag := reply[header.len]
	if flag !in [`0`, `1`]! || reply[header.len + 1] != `\t` || reply[reply.len - 1] != `\n` {
		return error('invalid service log counts')
	}
	count := unsafe { tos(&reply.str[start], reply.len - start - 1) }
	if count[0] < `0` || count[0] > `9` || (count.len > 1 && count[0] == `0`) {
		return error('invalid service log line count')
	}
	lines := int(sessioncore.number(count, 0, requested)!)
	if flag == `1` && lines == 0 { return error('empty service log counts cannot be truncated') }
	return ServiceLogCounts{lines: lines, truncated: flag == `1`}
}

pub fn service_log_counts(name string, lines int) !ServiceLogCounts {
	reply := request_service_log(name, lines, sessioncore.service_log_counts_format)!
	defer { unsafe { reply.free() } }
	return parse_service_log_counts(reply, lines)
}
