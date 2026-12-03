// SPDX-License-Identifier: GPL-2.0-or-later
module main

import desktop.diagnosticlog
import os

fn check_boot_status(args []string, state string, start bool, elapsed ?int, missed int, unavailable int) ! {
	result := run(program, ['boot-status', ...args])
	elapsed_field := if seconds := elapsed { ',"elapsed_seconds":${seconds}' } else { '' }
	expected := '{"version":1,"state":"${state}","start_retained":${start}${elapsed_field},"deadline_misses":${missed},"unavailable_checks":${unavailable}}\n'
	if result.exit_code != 0 || result.output != expected {
		return error('unexpected retained boot status for ${args}: ${result.output}')
	}
}

fn ordinary_boot_status(previous string) ! {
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
	journal.append(start)!
	check_boot_status([], 'started', true, none, 0, 0)!
	child := C.fork()
	if child == 0 {
		ordinary_boot_status(previous) or {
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
}
