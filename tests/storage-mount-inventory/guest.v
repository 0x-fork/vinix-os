// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import json2
import mountinventory
import os
import time

#include <fcntl.h>
#include <sched.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/syscall.h>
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
const private_path = '/tmp/private-capacity/child'
const covered_path = '/tmp/covered-capacity'
const capacity_fill = source_path + '/interval-fill'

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

fn capacity_report(result os.Result) !mountinventory.Capacity {
	if result.exit_code != 0 { return error('filesystem capacity failed. ${result.output}') }
	report := json2.decode[mountinventory.Capacity](result.output)!
	if report.version != 1 || report.allocation_unit_bytes == 0
		|| report.available_bytes > report.free_bytes || report.free_bytes > report.total_bytes
		|| result.output != json2.encode(report) + '\n' {
		return error('invalid filesystem capacity. ${result.output}')
	}
	return report
}

fn check_capacity() ! {
	read_write := capacity_report(run(admin, ['storage', 'capacity-json', source_path]))!
	read_only := capacity_report(run(admin, ['storage', 'capacity-json', bind_path]))!
	if read_write.read_only || !read_only.read_only || read_write.total_bytes == 0
		|| read_only.total_bytes != read_write.total_bytes
		|| read_only.allocation_unit_bytes != read_write.allocation_unit_bytes {
		return error('capacity did not use the caller’s private mounts and their read-only flags')
	}
	proc_args := ['storage', 'capacity-json', '/proc']
	proc_result := run(admin, proc_args)
	proc := capacity_report(proc_result)!
	if proc.total_bytes != 0 || proc_result != run('/usr/sbin/vinix-system', ['filesystem-capacity-json', '/proc']) {
		return error('capacity did not preserve zero counters or direct command output')
	}
	denied := run(admin, ['storage', 'capacity-json', private_path])
	missing := run(admin, ['storage', 'capacity-json', '/tmp/nonexistent-capacity'])
	extra := run(admin, [...proc_args, 'extra'])
	help := run(admin, ['help', 'storage'])
	if denied.exit_code != 1 || missing.exit_code != 1 || denied.output.contains('{')
		|| missing.output.contains('{') || extra.exit_code != 2 || help.exit_code != 0
		|| !help.output.contains('storage capacity-json PATH') {
		return error('filesystem capacity access, error handling or discoverability differed')
	}
}

fn interval_report(result os.Result) !mountinventory.CapacityInterval {
	if result.exit_code != 0 { return error('capacity interval failed. ${result.output}') }
	report := json2.decode[mountinventory.CapacityInterval](result.output, strict: true)!
	if report.version != 1 || report.elapsed_ms < 950 || result.output != json2.encode(report) + '\n' {
		return error('invalid capacity interval. ${result.output}')
	}
	for capacity in [report.before, report.after] {
		if capacity.version != 1 || capacity.allocation_unit_bytes == 0
			|| capacity.available_bytes > capacity.free_bytes || capacity.free_bytes > capacity.total_bytes {
			return error('capacity interval contains invalid filesystem counters')
		}
	}
	return report
}

fn start_capacity_sampler(path string) os.Process {
	mut sampler := os.new_process(admin)
	sampler.set_args(['storage', 'capacity-interval-json', path, '3'])
	sampler.set_redirect_stdio()
	sampler.run()
	return sampler
}

fn wait_for_capacity_interval(mut sampler os.Process) ! {
	path := '/proc/${sampler.pid}/syscall'
	for _ in 0 .. 250 {
		if !sampler.is_alive() { break }
		active := os.read_file(path) or { '' }
		call := active.all_before(' ').int()
		if call == C.SYS_nanosleep || call == C.SYS_clock_nanosleep { return }
		time.sleep(8 * time.millisecond)
	}
	return error('capacity sampler did not wait after the first reading')
}

fn close_capacity_sampler(mut sampler os.Process) {
	if sampler.is_alive() {
		sampler.signal_term()
		sampler.wait()
	}
	sampler.close()
}

fn write_capacity_fixture() ! {
	mut file := os.open_file(capacity_fill, 'w')!
	defer { file.close() }
	data := []u8{len: 64 * 1024, init: 0x51}
	for _ in 0 .. 128 {
		if file.write(data)! != data.len { return error('short write to the capacity fixture') }
	}
}

fn check_capacity_interval() ! {
	direct := '/usr/sbin/vinix-system'
	proc := interval_report(run(direct, ['filesystem-capacity-interval-json', '/proc', '1']))!
	if proc.before.total_bytes != 0 || proc.before != proc.after {
		return error('capacity interval did not preserve the zero-sized procfs readings')
	}
	mut sampler := start_capacity_sampler(bind_path)
	defer { close_capacity_sampler(mut sampler) }
	wait_for_capacity_interval(mut sampler)!
	write_capacity_fixture()!
	output := sampler.stdout_slurp() + sampler.stderr_slurp()
	sampler.wait()
	observed := interval_report(os.Result{exit_code: sampler.code, output: output})!
	if observed.elapsed_ms < 2950 || !observed.before.read_only || !observed.after.read_only
		|| observed.before.total_bytes != observed.after.total_bytes
		|| observed.before.free_bytes <= observed.after.free_bytes
		|| observed.before.available_bytes <= observed.after.available_bytes {
		return error('capacity interval missed the write through the writable alias of a read-only bind')
	}
	denied := run(admin, ['storage', 'capacity-interval-json', private_path, '1'])
	invalid := run(direct, ['filesystem-capacity-interval-json', '/proc', '0'])
	extra := run(admin, ['storage', 'capacity-interval-json', '/proc', '1', 'extra'])
	help := run(admin, ['help', 'storage'])
	if denied.exit_code != 1 || invalid.exit_code != 1 || extra.exit_code != 2
		|| denied.output.contains('{') || invalid.output.contains('{') || help.exit_code != 0
		|| !help.output.contains('storage capacity-interval-json PATH SECONDS') {
		return error('capacity interval access, argument handling or help differed')
	}
}

fn check_capacity_interval_mount_replacement() ! {
	selector := '/tmp/capacity-interval-selector'
	os.symlink(source_path, selector)!
	defer { os.rm(selector) or {} }
	mut sampler := start_capacity_sampler(selector)
	defer { close_capacity_sampler(mut sampler) }
	wait_for_capacity_interval(mut sampler)!
	os.rm(selector)!
	os.symlink(bind_path, selector)!
	output := sampler.stdout_slurp()
	diagnostic := sampler.stderr_slurp()
	sampler.wait()
	if sampler.code != 1 || output != '' || !diagnostic.contains('filesystem mount changed') {
		return error('capacity interval accepted a different bind mount of the same device')
	}
}

fn check_mount_capacities(mounts mountinventory.Inventory) ! {
	args := ['storage', 'mounts-capacity-json']
	result := run(admin, args)
	direct := run('/usr/sbin/vinix-system', ['mounts-capacity-json'])
	if result.exit_code != 0 || direct.exit_code != 0 {
		return error('mount capacity inventory failed. ${result.output}${direct.output}')
	}
	report := json2.decode[mountinventory.CapacityInventory](result.output)!
	direct_report := json2.decode[mountinventory.CapacityInventory](direct.output)!
	if report.version != 1 || direct_report.version != 1 || report.mounts.len != mounts.mounts.len
		|| direct_report.mounts.len != mounts.mounts.len {
		return error('mount capacity inventory changed the mount table')
	}
	for i, row in report.mounts {
		if json2.encode(row.mount) != json2.encode(mounts.mounts[i])
			|| json2.encode(row.mount) != json2.encode(direct_report.mounts[i].mount)
			|| row.status != direct_report.mounts[i].status {
			return error('mount capacity inventory changed mount metadata. ${json2.encode(row)}')
		}
		if row.status == .measured {
			capacity := row.capacity or { return error('a measured mount has no capacity') }
			if capacity.version != 1 || capacity.allocation_unit_bytes == 0
				|| capacity.available_bytes > capacity.free_bytes
				|| capacity.free_bytes > capacity.total_bytes || capacity.read_only != row.mount.read_only {
				return error('invalid measured capacity. ${json2.encode(row)}')
			}
		} else if _ := row.capacity {
			return error('an unmeasured mount exposed capacity. ${json2.encode(row)}')
		}
	}
	for point in [escaped_source, escaped_bind, '/proc'] {
		rows := report.mounts.filter(it.mount.mount_point == point && it.status == .measured)
		if rows.len != 1 { return error('no confirmed capacity at ${point}. ${result.output}') }
		capacity := rows[0].capacity or { return error('missing measured capacity at ${point}') }
		if (point == '/proc') != (capacity.total_bytes == 0) {
			return error('unexpected total capacity at ${point}. ${json2.encode(capacity)}')
		}
	}
	restricted := report.mounts.filter(it.mount.mount_point == private_path)
	covered := report.mounts.filter(it.mount.mount_point == covered_path)
	if restricted.len != 1 || restricted[0].status != .unavailable || covered.len != 2
		|| covered.filter(it.status == .different_mount).len != 1
		|| covered.filter(it.status == .measured).len != 1 {
		return error('restricted or covered mount received an incorrect capacity. ${result.output}')
	}
	extra := run(admin, [...args, '/proc/1/mountinfo'])
	direct_extra := run('/usr/sbin/vinix-system', ['mounts-capacity-json', '/tmp'])
	help := run(admin, ['help', 'storage'])
	if extra.exit_code != 2 || direct_extra.exit_code != 1 || help.exit_code != 0
		|| !help.output.contains('storage mounts-capacity-json') {
		return error('mount capacity inventory argument dispatch failed')
	}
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
	for path in [private_path, covered_path, covered_path] {
		if C.mount(c'tmpfs', &char(path.str), c'tmpfs', 0, unsafe { nil }) != 0 {
			return error('could not attach fixture mount ${path}: ${os.last_error()}')
		}
	}
	os.write_file(capacity_fill, '')!
	os.chmod(capacity_fill, 0o666)!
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
	check_capacity()!
	check_mount_capacities(report)!
	check_capacity_interval()!
	check_capacity_interval_mount_replacement()!
}

fn qualify() ! {
	// mkdir_all treats a backslash as a path separator.
	if C.mkdir(&char(source_path.str), 0o755) != 0 || C.mkdir(&char(bind_path.str), 0o755) != 0 {
		return error('could not create the namespace mountpoints: ${os.last_error()}')
	}
	if C.mkdir(c'/tmp/private-capacity', 0o700) != 0 || C.mkdir(private_path.str, 0o755) != 0 {
		return error('could not create the restricted capacity path: ${os.last_error()}')
	}
	if C.mkdir(covered_path.str, 0o755) != 0 {
		return error('could not create the covered mountpoint: ${os.last_error()}')
	}
	capacity_report(run(admin, ['storage', 'capacity-json', private_path]))!
	child := run('/sbin/init', ['--ordinary-namespace'])
	if child.exit_code != 0 { return error(child.output.trim_space()) }
	parent := snapshot()!
	if parent.mounts.any(it.mount_point in [escaped_source, escaped_bind, private_path, covered_path]) {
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
	mut message := 'HWTEST CAPACITY PASS caller namespace, read-only bind, and restricted path\n' +
		'HWTEST MOUNT CAPACITY PASS descriptor identity, covered and restricted mounts\n' +
		'HWTEST CAPACITY INTERVAL PASS monitored allocation, caller scope, and replaced mount refusal\n' +
		'HWTEST PASS mounts-json uid=1000 private namespace and read-only bind\n'
	qualify() or {
		message = 'HWTEST FAIL mounts-json. ${err.msg()}\n'
	}
	C.write(serial, message.str, uint(message.len))
	C.reboot(0x4321fedc)
	for { time.sleep(time.second) }
}
