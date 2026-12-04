// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.diagnosticlog
import json2

const boot_status_usage = 'boot-status [--current-boot|--previous-boot|--boot-id UUID]'
const compare_boot_status_usage = 'compare-boot-status [--current-vs-previous|BEFORE_UUID AFTER_UUID]'
const boot_status_history_command = 'boot-status-history'
const export_boot_status_command = 'export-boot-status'
const boot_status_history_usage = '${boot_status_history_command} N'
const export_boot_status_usage = '${export_boot_status_command} N'

fn print_boot_status(args []string) ! {
	previous := args == ['--previous-boot']
	explicit := args.len == 2 && args[0] == '--boot-id'
	if explicit && !diagnosticlog.valid_boot_id(args[1]) {
		return error('diagnostics --boot-id requires a canonical lowercase boot UUID')
	}
	if !explicit && !previous && args.len != 0 && args != ['--current-boot'] {
		return error('usage: vinix-diagnostics ${boot_status_usage}')
	}
	journal := diagnosticlog.system()!
	boot_id := if explicit { args[1] } else { diagnosticlog.current_boot_id()! }
	defer {
		if !explicit {
			unsafe { boot_id.free() }
		}
	}
	line := json2.encode(journal.boot_status(boot_id, previous)!)
	defer {
		unsafe { line.free() }
	}
	println(line)
}

fn print_boot_status_comparison(args []string) ! {
	automatic := args.len == 0 || (args.len == 1 && args[0] == compare_previous_selector)
	if !automatic && (args.len != 2 || args[0].starts_with('-') || args[1].starts_with('-')) {
		return error('usage: vinix-diagnostics ${compare_boot_status_usage}')
	}
	if !automatic && (!diagnosticlog.valid_boot_id(args[0]) || !diagnosticlog.valid_boot_id(args[1])) {
		return error('diagnostics compare-boot-status requires two canonical lowercase boot UUIDs')
	}
	journal := diagnosticlog.system()!
	report := if automatic {
		boot_id := diagnosticlog.current_boot_id()!
		defer { unsafe { boot_id.free() } }
		journal.compare_current_previous_boot_status(boot_id)!
	} else {
		journal.compare_boot_status(args[0], args[1])!
	}
	line := json2.encode(report)
	defer { unsafe { line.free() } }
	println(line)
}

fn print_recent_boot_status(command string, args []string) ! {
	if args.len != 1 {
		return error('usage: vinix-diagnostics ${command} N')
	}
	limit := decimal(args[0]) or { 0 }
	if limit < 1 || limit > diagnosticlog.max_boot_status_history {
		return error('diagnostics ${command} requires 1 to ${diagnosticlog.max_boot_status_history} boots')
	}
	journal := diagnosticlog.system()!
	history := journal.boot_status_history(limit)!
	defer { history.release() }
	line := if command == export_boot_status_command { json2.encode(history.counts()) }
	else { json2.encode(history) }
	defer { unsafe { line.free() } }
	println(line)
}
