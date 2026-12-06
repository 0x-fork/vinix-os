// SPDX-License-Identifier: GPL-2.0-or-later
module main

import crypto.sha256
import guesthost
import hosttest
import json2
import os

fn file_hash(path string) !string {
	return sha256.sum(os.read_bytes(path)!).hex()
}

fn archive_bytes(mut output os.File, bytes []u8) ! {
	unsafe { output.write_full_buffer(bytes.data, usize(bytes.len))! }
}

// A minimal newc archive needs no host root privileges, cpio executable or
// device nodes. In particular the console entry exists before PID 1 mounts
// devtmpfs, so early init errors still have a serial descriptor.
fn archive_entry(mut output os.File, name string, mode u32, contents []u8,
	inode u32, major u32, minor u32) ! {
	if u64(contents.len) > 0xffffffff { return error('initramfs member is too large') }
	fields := [inode, mode, u32(0), 0, 1, 0, u32(contents.len), 0, 0, major, minor, u32(name.len + 1),
		0]
	header := '070701' + fields.map('${it:08x}').join('')
	archive_bytes(mut output, header.bytes())!
	archive_bytes(mut output, name.bytes())!
	archive_bytes(mut output, [u8(0)])!
	archive_bytes(mut output, []u8{len: (4 - (110 + name.len + 1) % 4) % 4})!
	archive_bytes(mut output, contents)!
	archive_bytes(mut output, []u8{len: (4 - contents.len % 4) % 4})!
}

fn make_archive(path string, init string, probe string, module_path string) ! {
	mut output := os.create(path)!
	defer { output.close() }
	for index, name in ['.', 'dev', 'proc', 'tmp'] {
		archive_entry(mut output, name, u32(0o040755), []u8{}, u32(index + 1), 0, 0)!
	}
	archive_entry(mut output, 'dev/console', 0o020600, []u8{}, 5, 5, 1)!
	archive_entry(mut output, 'init', 0o100755, os.read_bytes(init)!, 6, 0, 0)!
	archive_entry(mut output, 'ntsync-test', 0o100755, os.read_bytes(probe)!, 7, 0, 0)!
	if module_path != '' {
		archive_entry(mut output, 'ntsync.ko', 0o100600, os.read_bytes(module_path)!, 8, 0, 0)!
	}
	archive_entry(mut output, 'TRAILER!!!', 0, []u8{}, 0, 0, 0)!
	output.flush()
	archive_bytes(mut output, []u8{len: int((512 - os.file_size(path) % 512) % 512)})!
}

fn run_reference() ! {
	options := guesthost.parse(os.args[1..], [
		hosttest.Option{ name: '--arch', value: true, choices: ['aarch64', 'x86_64'] },
		hosttest.Option{ name: '--kernel', value: true },
		hosttest.Option{ name: '--module', value: true },
		hosttest.Option{ name: '--probe', value: true },
		hosttest.Option{ name: '--state-dir', value: true },
		hosttest.Option{ name: '--timeout', value: true },
		hosttest.Option{ name: '--qemu', value: true },
		hosttest.Option{ name: '--qemu-data', value: true },
		hosttest.Option{ name: '--bios', value: true },
		hosttest.Option{ name: '--build-only' },
	], [], 'Usage: reference.v --arch x86_64|aarch64 --kernel LINUX --probe EXACT-ELF --state-dir FRESH-DIR [--module ntsync.ko] [--timeout SECONDS] [--qemu EXECUTABLE] [--qemu-data DIRECTORY] [--bios FILE] [--build-only]')!
	for name in ['--arch', '--kernel', '--probe', '--state-dir'] {
		if !options.has(name) { return error('missing required ' + name) }
	}
	timeout := options.integer('--timeout', 600)!
	if timeout <= 0 { return error('timeout must be positive') }
	arch := options.value('--arch', '')
	if options.has('--bios') && arch != 'x86_64' { return error('--bios is an x86_64 option') }
	kernel := os.real_path(options.value('--kernel', ''))
	probe := os.real_path(options.value('--probe', ''))
	module_path := if options.has('--module') {
		os.real_path(options.value('--module', ''))
	} else {
		''
	}
	for input in [kernel, probe] {
		if !os.is_file(input) { return error('missing input file: ' + input) }
	}
	if module_path != '' && !os.is_file(module_path) {
		return error('missing module: ' + module_path)
	}
	state := options.value('--state-dir', '')
	if os.exists(state) { return error('state directory must be fresh') }
	os.mkdir_all(state)!
	work := os.real_path(state)
	os.mkdir(work + '/build')!
	root := os.real_path(os.dir(@FILE) + '/../..')
	init := guesthost.compile_init(root + '/tests/ntsync/reference/bootinit/core.v', work + '/build', arch, false)!
	archive := work + '/initramfs.cpio'
	make_archive(archive, init, probe, module_path)!
	qemu := options.value('--qemu', if arch == 'x86_64' {
		'qemu-system-x86_64'
	} else {
		'qemu-system-aarch64'
	})
	mut command := [qemu, '-accel', 'tcg', '-m', '512M', '-smp', '4', '-display', 'none', '-serial',
		'stdio', '-monitor', 'none', '-nic', 'none', '-no-reboot']
	if options.has('--qemu-data') {
		command << ['-L', os.real_path(options.value('--qemu-data', ''))]
	}
	if arch == 'x86_64' { command << ['-vga', 'none'] }
	if options.has('--bios') { command << ['-bios', os.real_path(options.value('--bios', ''))] }
	if arch == 'aarch64' { command << ['-machine', 'virt', '-cpu', 'cortex-a72'] }
	command << ['-kernel', kernel, '-initrd', archive, '-append',
		'console=' + if arch == 'x86_64' { 'ttyS0' } else { 'ttyAMA0' } + ' rdinit=/init panic=-1 quiet']
	mut hashes := {
		'linux_kernel': json2.Any(file_hash(kernel)!)
		'probe':        json2.Any(file_hash(probe)!)
		'init':         json2.Any(file_hash(init)!)
		'init_source':  json2.Any(file_hash(root + '/tests/ntsync/reference/bootinit/core.v')!)
		'runner':       json2.Any(file_hash(@FILE)!)
		'initramfs':    json2.Any(file_hash(archive)!)
	}
	if module_path != '' { hashes['module'] = file_hash(module_path)! }
	if options.has('--bios') {
		hashes['bios'] = file_hash(os.real_path(options.value('--bios', '')))!
	}
	os.write_file(work + '/inputs.json', json2.encode({
		'architecture': json2.Any(arch)
		'kernel':       json2.Any(kernel)
		'module':       json2.Any(module_path)
		'probe':        json2.Any(probe)
		'command':      json2.Any(command.map(json2.Any(it)))
		'hashes':       json2.Any(hashes)
	}, prettify: true) + '\n')!
	if options.has('--build-only') {
		println(archive)
		return
	}
	result := guesthost.boot(command, os.environ(), work,
		['NTSYNC CONFORMANCE: PASS', 'NTSYNC REFERENCE BOOT: PASS'],
		['NTSYNC FAIL:', 'NTSYNC CONFORMANCE: FAIL', 'NTSYNC REFERENCE BOOT: FAIL', 'Kernel panic'],
		timeout, true)!
	os.write_file(work + '/result.json', json2.encode({
		'passed':       json2.Any(result == 0)
		'status':       json2.Any(result)
		'probe_sha256': json2.Any(file_hash(probe)!)
		'log_sha256':   json2.Any(file_hash(work + '/serial.log')!)
	}, prettify: true) + '\n')!
	if result != 0 { return error('Linux reference boot failed; see ' + work + '/serial.log') }
}

fn main() {
	run_reference() or {
		eprintln(err.msg())
		exit(1)
	}
}
