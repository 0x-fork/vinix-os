// SPDX-License-Identifier: GPL-2.0-or-later
module main

import desktop.diagnosticlog
import json2
import os

fn check_boot_status(args []string, state string, start bool, elapsed ?int, missed int, unavailable int) ! {
	result := run(program, ['boot-status', ...args])
	elapsed_field := if seconds := elapsed { ',"elapsed_seconds":${seconds}' } else { '' }
	expected := '{"version":1,"state":"${state}","start_retained":${start}${elapsed_field},"deadline_misses":${missed},"unavailable_checks":${unavailable}}\n'
	if result.exit_code != 0 || result.output != expected {
		return error('unexpected retained boot status for ${args}: ${result.output}')
	}
}

fn ordinary_boot_status(previous string, live string) ! {
	if C.setgid(1000) != 0 || C.setuid(1000) != 0 || C.geteuid() != 1000 {
		return error('cannot enter the ordinary diagnostics account')
	}
	for args in [[]string{}, ['--previous-boot'], ['--boot-id', previous]] {
		denied := run(program, ['boot-status', ...args])
		if denied.exit_code != 1 || !denied.output.contains('require root') || denied.output.contains('"state"') {
			return error('ordinary account received system boot status: ${denied.output}')
		}
	}
	denied := run(admin_program, ['diagnostics', 'boot-status'])
	if denied.exit_code != 1 || !denied.output.contains('require root') || denied.output.contains('"state"') {
		return error('the administrative command exposed the system boot status: ${denied.output}')
	}
	comparisons := [run(program, ['compare-boot-status']),
		run(program, ['compare-boot-status', previous, live]),
		run(admin_program, ['diagnostics', 'compare-boot-status'])]
	for result in comparisons {
		if result.exit_code != 1 || !result.output.contains('require root') || result.output.contains('"before"') {
			return error('ordinary account received a boot status comparison')
		}
	}
}

fn check_status_comparison(result os.Result, expected diagnosticlog.BootStatusComparison) ! {
	if result.exit_code != 0 || result.output != json2.encode(expected) + '\n' {
		return error('unexpected boot status comparison: ${result.output}')
	}
}

fn test_boot_status_guest() ! {
	journal := diagnosticlog.system()!
	live := diagnosticlog.current_boot_id()!
	previous := 'fedcba98-7654-4321-a234-56789abcdef0'
	check_boot_status([], 'no_probe_records', false, none, 0, 0)!
	missing := run(program, ['boot-status', '--previous-boot'])
	if missing.exit_code != 1 || !missing.output.contains('no previous boot') {
		return error('missing previous boot was not reported: ${missing.output}')
	}
	missing_pair := run(program, ['compare-boot-status'])
	if missing_pair.exit_code != 1 || !missing_pair.output.contains('no previous boot')
		|| missing_pair.output.contains('"before"') {
		return error('comparison did not refuse a missing previous boot: ${missing_pair.output}')
	}
	start := diagnosticlog.Event{ ...diagnosticlog.event(.boot_started, 'init', 0, 0), boot_id: live }
	prior := diagnosticlog.Event{ ...diagnosticlog.event(.desktop_timeout, 'desktop', 0, 45), boot_id: previous }
	journal.append(start)!
	mut active := os.open_append(system_log)!
	active.write_string(diagnosticlog.json_line(prior) + '\n')!
	active.close()
	check_boot_status(['--current-boot'], 'started', true, none, 0, 0)!
	check_boot_status(['--previous-boot'], 'deadline_exceeded', false, 45, 1, 0)!
	os.mv(system_log, '/var/log/vinix-diagnostics/events.previous.jsonl')!
	journal.append(diagnosticlog.Event{ ...diagnosticlog.event(.desktop_probe_unavailable, 'desktop', 0, 45), boot_id: live })!
	check_boot_status([], 'probe_unavailable', true, 45, 0, 1)!
	journal.append(diagnosticlog.Event{ ...diagnosticlog.event(.desktop_ready, 'desktop', 0, 53), boot_id: live })!
	journal.append(diagnosticlog.Event{ ...diagnosticlog.event(.process_crash, 'private-boot-app', 4711, 11), boot_id: live })!
	check_boot_status([], 'ready', true, 53, 0, 1)!
	check_boot_status(['--boot-id', live], 'ready', true, 53, 0, 1)!
	check_boot_status(['--boot-id', previous], 'deadline_exceeded', false, 45, 1, 0)!
	admin := run(admin_program, ['diagnostics', 'boot-status'])
	direct := run(program, ['boot-status'])
	if admin.exit_code != 0 || admin.output != direct.output {
		return error('the administrative command did not report the current boot: ${admin.output}')
	}
	refused := run(admin_program, ['diagnostics', 'boot-status', '--previous-boot'])
	if refused.exit_code != 2 || refused.output.contains('"state"') {
		return error('the administrative command accepted a boot selector')
	}
	expected := diagnosticlog.BootStatusComparison{
		before: diagnosticlog.BootStatus{state: .deadline_exceeded, elapsed_seconds: 45, deadline_misses: 1}
		after:  diagnosticlog.BootStatus{state: .ready, start_retained: true, elapsed_seconds: 53, unavailable_checks: 1}
	}
	check_status_comparison(run(program, ['compare-boot-status']), expected)!
	check_status_comparison(run(program, ['compare-boot-status', '--current-vs-previous']), expected)!
	check_status_comparison(run(program, ['compare-boot-status', previous, live]), expected)!
	check_status_comparison(run(admin_program, ['diagnostics', 'compare-boot-status']), expected)!
	invalid_pair := run(program, ['compare-boot-status', live, live])
	if invalid_pair.exit_code != 1 || !invalid_pair.output.contains('two distinct boot UUIDs')
		|| invalid_pair.output.contains('"before"') {
		return error('comparison accepted the current boot twice')
	}
	refused_pair := run(admin_program, ['diagnostics', 'compare-boot-status', previous, live])
	if refused_pair.exit_code != 2 || refused_pair.output.contains('"before"') {
		return error('the administrative comparison accepted explicit selectors')
	}
	mut later := os.open_append(system_log)!
	prior_ready := diagnosticlog.Event{...diagnosticlog.event(.desktop_ready, 'desktop', 0, 61), boot_id: previous}
	later.write_string(diagnosticlog.json_line(prior_ready) + '\n')!
	later.close()
	check_status_comparison(run(program, ['compare-boot-status']), diagnosticlog.BootStatusComparison{
		...expected
		before: diagnosticlog.BootStatus{state: .ready, elapsed_seconds: 61, deadline_misses: 1}
		ready_elapsed_delta_seconds: i64(-8)
	})!
	journal.append(start)!
	check_boot_status([], 'started', true, none, 0, 0)!
	child := C.fork()
	if child == 0 {
		ordinary_boot_status(previous, live) or {
			report(err.msg())
			C._exit(1)
			return
		}
		C._exit(0)
		return
	}
	mut status := 0
	if child < 0 || C.waitpid(child, &status, 0) != child || status != 0 {
		return error('ordinary account boot status checks failed')
	}
	report('HWTEST BOOT STATUS PASS selected probe attempt, retained deadlines and root-only access')
	report('HWTEST BOOT STATUS COMPARISON PASS retained outcomes, elapsed delta and root-only access')
}
