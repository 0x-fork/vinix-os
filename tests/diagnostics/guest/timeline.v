// SPDX-License-Identifier: GPL-2.0-or-later
module main

import desktop.diagnosticlog
import json2
import os

fn check_timeline_export(result os.Result, buckets [][]diagnosticlog.Count) ! {
	expected := json2.encode(diagnosticlog.Timeline{
		uptime_from_ms: 5000
		bucket_ms:      1000
		buckets:        buckets
	})
	if result.exit_code != 0 || result.output != expected + '\n' {
		return error('timeline did not match the selected boot and buckets: ${result.output}')
	}
}

fn qualify_timeline(journal diagnosticlog.Journal, path string) ! {
	boot := diagnosticlog.current_boot_id()!
	old_boot := 'fedcba98-7654-4321-a234-56789abcdef0'
	base := diagnosticlog.Event{
		...diagnosticlog.event(.service_started, 'private-test-unit', 9361, 12)
		boot_id:   boot
		uptime_ms: 4999
	}
	journal.append(base)!
	journal.append(diagnosticlog.Event{ ...base, uptime_ms: 5000 })!
	journal.append(diagnosticlog.Event{ ...base, uptime_ms: 5999 })!
	journal.append(diagnosticlog.Event{ ...base, kind: .service_exited, uptime_ms: 6000 })!
	journal.append(diagnosticlog.Event{ ...base, component: 'other', uptime_ms: 7000 })!
	journal.append(diagnosticlog.Event{ ...base, uptime_ms: 8000 })!
	mut active := os.open_append(path)!
	defer { active.close() }
	prior_record := diagnosticlog.Event{ ...base, boot_id: old_boot, uptime_ms: 7000 }
	legacy := diagnosticlog.Event{ ...base, boot_id: '', uptime_ms: 7000 }
	active.write_string('${diagnosticlog.json_line(prior_record)}\n${diagnosticlog.json_line(legacy)}\n')!
	active.flush()
	args := ['export-timeline', '1000', '3', '--uptime-from-ms', '5000', '--component',
		'private-test-unit']
	empty := []diagnosticlog.Count{}
	current := [[diagnosticlog.Count{.service_started, 2}], [diagnosticlog.Count{.service_exited, 1}],
		empty]
	check_timeline_export(run(program, args), current)!
	check_timeline_export(run(program, [...args, '--current-boot']), current)!
	prior := [empty, empty, [diagnosticlog.Count{.service_started, 1}]]
	check_timeline_export(run(program, [...args, '--previous-boot']), prior)!
	check_timeline_export(run(program, [...args, '--boot-id', old_boot]), prior)!
	check_timeline_export(run(program, [...args, '--kind', 'service_exited']),
		[empty, [diagnosticlog.Count{.service_exited, 1}], empty])!
}

fn test_timeline_guest() ! {
	qualify_timeline(diagnosticlog.system()!, system_log)!
	os.chown(private_home, 1000, 1000)!
	child := C.fork()
	if child == 0 {
		qualify_ordinary_timeline() or {
			report(err.msg())
			C._exit(1)
			return
		}
		C._exit(0)
		return
	}
	mut status := 0
	if child < 0 || C.waitpid(child, &status, 0) != child || status != 0 {
		return error('ordinary account timeline checks failed')
	}
	report('HWTEST JOURNAL TIMELINE PASS bucket boundaries, boot selection, redaction and caller scope')
}

fn qualify_ordinary_timeline() ! {
	if C.setgid(1000) != 0 || C.setuid(1000) != 0 || C.geteuid() != 1000 {
		return error('cannot enter the ordinary diagnostics account')
	}
	os.setenv('HOME', private_home, true)
	qualify_timeline(diagnosticlog.session(private_home)!, '${private_home}/.vinix-diagnostics/events.jsonl')!
	denied := run(program, ['export-timeline', '1000', '1', '--system'])
	if denied.exit_code != 1 || !denied.output.contains('require root') || denied.output.contains('{') {
		return error('ordinary account received a system journal timeline')
	}
}
