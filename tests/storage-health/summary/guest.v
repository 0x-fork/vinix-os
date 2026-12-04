// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import json2
import os

#include <fcntl.h>
#include <unistd.h>
#include <sys/wait.h>

fn C.fork() int
fn C.setgid(u32) int
fn C.setuid(u32) int
fn C.waitpid(int, &i32, int) int
fn C.pause() int

const serial_device = $if arm64 { c'/dev/console' } $else { c'/dev/com1' }
const admin = '/usr/bin/vinix-admin'
const volume = '/usr/sbin/vinix-volume'
const device = $if arm64 { '/dev/vda' } $else { '/dev/sd0' }

struct Result {
	code       int
	output     string
	diagnostic string
}

fn capture(command string, args []string) Result {
	mut process := os.new_process(command)
	defer { process.close() }
	process.set_args(args)
	process.set_redirect_stdio()
	process.run()
	output := process.stdout_slurp()
	diagnostic := process.stderr_slurp()
	process.wait()
	return Result{process.code, output, diagnostic}
}

fn check_health(path string, protocol string, status string, expected_code int) !map[string]json2.Any {
	direct := capture(volume, ['health-json', path])
	alias := capture(admin, ['storage', 'health-json', path])
	if direct.code != expected_code || alias.code != expected_code || direct.output != alias.output
		|| direct.diagnostic != '' || alias.diagnostic != '' {
		return error('unexpected health result for ${path}: ${direct}, ${alias}')
	}
	fields := json2.decode[map[string]json2.Any](alias.output)!
	if fields['version']!.int() != 1 || fields['protocol']!.str() != protocol || fields['status']!.str() != status
		|| 'serial' in fields || 'model' in fields || 'disk_id' in fields || 'firmware' in fields
		|| alias.output.contains('VINIXHEALTHPRIVATE') {
		return error('unexpected health fields: ${alias.output}')
	}
	return fields
}

fn check_refusal(path string, expected string) ! {
	result := capture(admin, ['storage', 'health-json', path])
	if result.code != 1 || result.output != '' || !result.diagnostic.contains(expected) {
		return error('unexpected refusal for ${path}: ${result}')
	}
}

fn ordinary_read() ! {
	$if amd64 {
		check_health(device, 'ata', 'healthy', 0)!
	}
	check_refusal('/root/health-json-device', 'Permission denied')!
}

fn check_account() ! {
	os.chmod('/root', 0o700)!
	os.symlink(device, '/root/health-json-device')!
	os.chmod(device, 0o644)!
	child := C.fork()
	if child == 0 {
		if C.setgid(1000) != 0 || C.setuid(1000) != 0 { exit(2) }
		ordinary_read() or {
			eprintln(err.msg())
			exit(1)
		}
		exit(0)
	}
	mut status := i32(0)
	if child < 0 || C.waitpid(child, &status, 0) != child || status != 0 {
		return error('ordinary account health check failed')
	}
}

fn qualify() ! {
	for args in [['health-json'], ['health-json', ''], ['health-json', device, 'extra']] {
		result := capture(volume, args)
		if result.code != 2 || result.output != '' || !result.diagnostic.contains('usage') {
			return error('invalid health arguments accepted: ${result}')
		}
	}
	check_refusal('/dev/null', 'vinix-volume: health')!
	$if amd64 {
		ata := check_health(device, 'ata', 'healthy', 0)!
		if !ata['smart_supported']!.bool() || !ata['smart_enabled']!.bool() || !ata['smart_data_available']!.bool() {
			return error('virtual ATA SMART fields are missing')
		}
		warning := check_health('/dev/nvme0n0', 'nvme', 'warning', 3)!
		if warning['critical_warning']!.int() != 8 || warning['scope']!.str() != 'controller' {
			return error('virtual NVMe warning bits differ')
		}
	} $else {
		check_refusal(device, 'vinix-volume: health')!
	}
	check_account()!
}

fn main() {
	fd := C.open(serial_device, C.O_WRONLY | C.O_CLOEXEC, 0)
	serial := if fd >= 0 { fd } else { 1 }
	start := 'HWTEST START block-health-json\n'
	C.write(serial, start.str, uint(start.len))
	mut result := 'HWTEST PASS block-health-json\n'
	qualify() or { result = 'HWTEST FAIL block-health-json: ${err.msg()}\n' }
	C.write(serial, result.str, uint(result.len))
	for { C.pause() }
}
