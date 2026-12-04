// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import json2
import os

fn mapping_review_json(operation string, args []string, fingerprint string) !map[string]json2.Any {
	verb := 'review-${operation}-json'
	report := checked([admin, 'storage', verb, ...args])!
	if report != checked([volume, verb, ...args])! || report.split_into_lines().len != 1 {
		return error('admin and direct mapping JSON differ: ${report}')
	}
	fields := json2.decode[map[string]json2.Any](report)!
	if fields['version']!.int() != 1 || fields['operation']!.str() != operation
		|| fields['device']!.str() != args[0] || fields['fingerprint']!.str() != fingerprint {
		return error('unexpected mapping review JSON: ${report}')
	}
	return fields
}

fn check_map_review_json(args []string, fingerprint string) !string {
	fields := mapping_review_json('map', args, fingerprint)!
	if fields.len != 12 || fields['disk_identity']!.str() != 'mbr:12345678'
		|| fields['disk_id']!.u64() == 0 || fields['disk_bytes']!.u64() != 8 * 1024 * 1024
		|| fields['sector_bytes']!.u64() != 512 || fields['slot']!.u64() != args[1].u64()
		|| fields['offset_bytes']!.u64() != args[2].u64() || fields['length_bytes']!.u64() != args[3].u64()
		|| fields['read_only']!.bool() != (args[4] == 'ro') {
		return error('incorrect mapping proposal geometry: ${fields}')
	}
	return fields['fingerprint']!.str()
}

fn check_change_review_json(operation string, args []string, fingerprint string, bytes u64) !string {
	fields := mapping_review_json(operation, args, fingerprint)!
	status := status_json_device(args[0], bytes)!
	if fields.len != 13 || fields['current_length_bytes']!.u64() != bytes {
		return error('incorrect mapping change geometry: ${fields}')
	}
	for name in ['disk_id', 'slot', 'generation', 'offset_bytes', 'sector_bytes', 'read_only',
		'encrypted'] {
		if fields[name]! != status[name]! {
			return error('review changed the live ${name}: ${fields}')
		}
	}
	target := fields['target_length_bytes']!
	if (operation == 'grow' && target.u64() != args[1].u64())
		|| (operation == 'remove' && target !is json2.Null) {
		return error('incorrect target length: ${fields}')
	}
	return fields['fingerprint']!.str()
}

fn denied_review_json(argv []string, code int, detail string) ! {
	mut command := os.new_process(argv[0])
	defer { command.close() }
	command.set_args(argv[1..])
	command.set_redirect_stdio()
	command.set_stdin_path('/dev/null')
	command.run()
	output := command.stdout_slurp()
	diagnostic := command.stderr_slurp()
	command.wait()
	if command.code != code || output != '' || !diagnostic.contains(detail) {
		return error('failed mapping review did not keep standard output empty: ${output} ${diagnostic}')
	}
}

fn check_review_json_failures(disk string) ! {
	denied_review_json([admin, 'storage', 'review-map-json', disk, '3', '3', '4096', 'ro'], 1,
		'mapping geometry')!
	denied_review_json([volume, 'review-map-json', '/dev/null', '3', '1048576', '4096', 'ro'], 1,
		'block device')!
	denied_review_json([volume, 'review-grow-json', '/dev/mapper/vinix4'], 2, 'usage')!
	denied_review_json([admin, 'storage', 'review-remove-json', '/dev/mapper/vinix04'], 1,
		'canonical')!
	mode := int(os.stat(disk)!.mode & 0o777)
	os.chmod(disk, 0o600)!
	defer { os.chmod(disk, mode) or {} }
	child := C.fork()
	if child == 0 {
		if C.setgid(1000) != 0 || C.setuid(1000) != 0 { exit(2) }
		denied_review_json([admin, 'storage', 'review-map-json', disk, '3', '1048576', '4096',
			'ro'], 1,
			'Permission denied') or {
			eprintln(err)
			exit(1)
		}
		exit(0)
	}
	mut status := i32(0)
	if child < 0 || C.waitpid(child, &status, 0) != child || status != 0 {
		return error('ordinary mapping review ignored device permissions')
	}
}
