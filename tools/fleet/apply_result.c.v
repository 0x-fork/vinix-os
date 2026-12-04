// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import os
import tools.fleet.fleetcore
import x.json2

#include <errno.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

struct ApplyAllOptions {
mut:
	preflight   string
	result_path string
}

fn apply_all_options(args []string) !ApplyAllOptions {
	if args.len < 3 || args.len > 7 || args.len % 2 == 0 { return error(usage) }
	mut options := ApplyAllOptions{}
	for index := 3; index < args.len; index += 2 {
		value := args[index + 1]
		if value == '' || value in ['--preflight', '--save-result'] { return error(usage) }
		match args[index] {
			'--preflight' {
				if options.preflight != '' { return error(usage) }
				options.preflight = value
			}
			'--save-result' {
				if options.result_path != '' { return error(usage) }
				options.result_path = value
			}
			else { return error(usage) }
		}
	}
	return options
}

struct FleetApplyHost {
	host string
mut:
	status string = 'skipped'
}

struct FleetApplyResult {
	format        int = 1
	review_sha256 string
mut:
	preflight   string
	exit_status ?int
	hosts       []FleetApplyHost
}

struct FleetApplyRun {
	fd int = -1
mut:
	result FleetApplyResult
}

fn start_apply_run(path string, review string, hosts []fleetcore.Host, preflight string) !FleetApplyRun {
	result := FleetApplyResult{
		review_sha256: review
		preflight:     preflight
		hosts:         hosts.map(FleetApplyHost{host: it.name})
	}
	if path == '' { return FleetApplyRun{result: result} }
	name := os.base(path)
	if name in ['', '.', '..'] || path.ends_with('/') || path.contains('\x00') {
		return error('choose a valid new fleet result file')
	}
	parent := os.dir(path)
	directory := C.open(parent.str, C.O_RDONLY | C.O_DIRECTORY | C.O_CLOEXEC)
	if directory < 0 { return error('cannot open the fleet result parent directory') }
	defer { C.close(directory) }
	fd := C.openat(directory, name.str, C.O_WRONLY | C.O_CREAT | C.O_EXCL | C.O_CLOEXEC | C.O_NOFOLLOW, 0o600)
	if fd < 0 { return error('cannot create a private fleet result file; choose a new file in a writable directory') }
	progress := FleetApplyRun{ fd: fd, result: result }
	if C.fchmod(fd, 0o600) != 0 {
		progress.close()
		return error('cannot set private permissions for the fleet result file')
	}
	progress.checkpoint() or {
		progress.close()
		return err
	}
	if C.fsync(directory) != 0 {
		progress.close()
		return error('cannot flush the fleet result parent directory')
	}
	return progress
}

fn (progress &FleetApplyRun) close() {
	if progress.fd >= 0 { C.close(progress.fd) }
}

fn (progress &FleetApplyRun) checkpoint() ! {
	if progress.fd < 0 { return }
	line := json2.encode(progress.result) + '\n'
	mut offset := 0
	for offset < line.len {
		count := C.write(progress.fd, unsafe { line.str + offset }, uint(line.len - offset))
		if count < 0 && C.errno == C.EINTR { continue }
		if count <= 0 { return error('cannot write the fleet result checkpoint; audit any attempted hosts before retrying') }
		offset += int(count)
	}
	if C.fsync(progress.fd) != 0 {
		return error('cannot flush the fleet result checkpoint; audit any attempted hosts before retrying')
	}
}

fn (mut progress FleetApplyRun) finish(code int) !int {
	println('Fleet apply summary')
	for host in progress.result.hosts {
		println('${host.host} ${host.status}')
	}
	progress.result.exit_status = code
	progress.checkpoint()!
	return code
}
