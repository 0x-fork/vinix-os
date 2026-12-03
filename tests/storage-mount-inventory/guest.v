// SPDX-License-Identifier: GPL-2.0-or-later
module main

import json2
import mountinventory
import os
import time

#include <fcntl.h>
#include <sched.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <unistd.h>

fn C.mount(&char, &char, &char, u64, voidptr) int
fn C.mkdir(&char, u32) int
fn C.unshare(int) int
fn C.setgid(u32) int
fn C.setuid(u32) int
fn C.geteuid() u32
fn C.reboot(int) int

const console = $if arm64 { c'/dev/console' } $else { c'/dev/com1' }
const admin = '/usr/bin/vinix-admin'
const source_path = r'/tmp/source mount\part'
const escaped_source = r'/tmp/source\040mount\134part'
const bind_path = '/tmp/bind mount'
const escaped_bind = r'/tmp/bind\040mount'

fn run(command string, args []string) os.Result {
	mut child := os.new_process(command)
	defer { child.close() }
	child.set_args(args)
	child.set_redirect_stdio()
	child.run()
	output := child.stdout_slurp() + child.stderr_slurp()
	child.wait()
	return os.Result{ exit_code: child.code, output: output }
}

fn snapshot() !mountinventory.Inventory {
	result := run(admin, ['storage', 'mounts-json'])
	if result.exit_code != 0 { return error('mount inventory failed. ${result.output}') }
	report := json2.decode[mountinventory.Inventory](result.output)!
	if report.version != 1 || result.output != json2.encode(report) + '\n'
		|| !report.mounts.any(it.mount_point == '/' && it.id > 0) {
		return error('invalid mount snapshot. ${result.output}')
	}
	return report
}

fn ordinary_namespace() ! {
	if C.unshare(C.CLONE_NEWNS) != 0 {
		return error('could not copy the mount namespace: ${os.last_error()}')
	}
	if C.mount(c'tmpfs', &char(source_path.str), c'tmpfs', 0, unsafe { nil }) != 0 {
		return error('could not mount the source tmpfs: ${os.last_error()}')
	}
	if C.mount(&char(source_path.str), &char(bind_path.str), unsafe { nil }, u64(C.MS_BIND),
		unsafe { nil }) != 0 {
		return error('could not attach the namespace bind mount: ${os.last_error()}')
	}
	if C.mount(c'none', &char(bind_path.str), unsafe { nil },
		u64(C.MS_BIND | C.MS_REMOUNT | C.MS_RDONLY | C.MS_NODEV), unsafe { nil }) != 0 {
		return error('could not make the bind mount read-only: ${os.last_error()}')
	}
	if C.setgid(1000) != 0 || C.setuid(1000) != 0 || C.geteuid() != 1000 {
		return error('could not enter the ordinary account')
	}
	report := snapshot()!
	sources := report.mounts.filter(it.mount_point == escaped_source)
	aliases := report.mounts.filter(it.mount_point == escaped_bind)
	if sources.len != 1 || aliases.len != 1 { return error('namespace attachments are missing') }
	source := sources[0]
	alias := aliases[0]
	if source.filesystem != 'tmpfs' || source.read_only || alias.filesystem != source.filesystem
		|| alias.root != escaped_source || alias.source != escaped_source || !alias.read_only
		|| 'nodev' !in alias.options || alias.id == source.id
		|| alias.device_major != source.device_major || alias.device_minor != source.device_minor
		|| !report.mounts.any(it.id == alias.parent_id) {
		return error('incorrect namespace mount topology. ${json2.encode(report)}')
	}
	text := run(admin, ['storage', 'mounts'])
	extra := run(admin, ['storage', 'mounts-json', '/proc/1/mountinfo'])
	if text.exit_code != 0 || !text.output.contains(escaped_bind) || extra.exit_code != 2 {
		return error('mount text or fixed argument dispatch failed')
	}
}

fn qualify() ! {
	// mkdir_all treats a backslash as a path separator.
	if C.mkdir(&char(source_path.str), 0o755) != 0 || C.mkdir(&char(bind_path.str), 0o755) != 0 {
		return error('could not create the namespace mountpoints: ${os.last_error()}')
	}
	child := run('/sbin/init', ['--ordinary-namespace'])
	if child.exit_code != 0 { return error(child.output.trim_space()) }
	parent := snapshot()!
	if parent.mounts.any(it.mount_point == escaped_source || it.mount_point == escaped_bind) {
		return error('the parent saw mounts from the copied namespace')
	}
}

fn main() {
	if os.args.len == 2 && os.args[1] == '--ordinary-namespace' {
		ordinary_namespace() or {
			eprintln(err.msg())
			exit(1)
		}
		return
	}
	fd := C.open(console, C.O_WRONLY | C.O_CLOEXEC, 0)
	serial := if fd >= 0 { fd } else { 1 }
	start := 'HWTEST START mounts-json\n'
	C.write(serial, start.str, uint(start.len))
	mut message := 'HWTEST PASS mounts-json uid=1000 private namespace and read-only bind\n'
	qualify() or {
		message = 'HWTEST FAIL mounts-json. ${err.msg()}\n'
	}
	C.write(serial, message.str, uint(message.len))
	C.reboot(0x4321fedc)
	for { time.sleep(time.second) }
}
