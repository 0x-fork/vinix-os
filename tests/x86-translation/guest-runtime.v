// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import hwhost
import os

fn stage_file(stage string, extras string, path string, machine u8) ! {
	source := stage + path
	if machine != 0 {
		mut file := os.open(source)!
		defer { file.close() }
		mut header := []u8{len: 20}
		if file.read(mut header)! != header.len || header[..4] != [u8(0x7f), `E`, `L`, `F`]
			|| header[18] != machine || header[19] != 0 {
			return error('wrong ELF architecture for ${path}')
		}
	}
	target := extras + path
	os.mkdir_all(os.dir(target))!
	os.cp(source, target)!
	os.chmod(target, 0o755)!
}

fn qualify(kernel string, stage string, alpine string, state string) ! {
	root := hwhost.find_root(@FILE)!
	host := hwhost.find_host(root, 'aarch64', '')!
	os.mkdir(state)!
	extras := state + '/extras'
	os.mkdir(extras)!
	hwhost.run_tool(['tar', '-xzf', alpine, '-C', extras], {}, state + '/alpine.log', 90)!
	// The mini-root's init is a BusyBox symlink. The fixture needs its own PID 1.
	os.rm(extras + '/sbin/init')!
	for arch, machine in {'x86_64': u8(62), 'i386': u8(3)} {
		stage_file(stage, extras, '/usr/bin/qemu-${arch}', 183)!
		private_root := '/usr/libexec/vinix-${arch}/root'
		stage_file(stage, extras, '${private_root}/bin/busybox', machine)!
		stage_file(stage, extras, '${private_root}/lib/ld-musl-${arch}.so.1', machine)!
	}
	for path in ['/usr/bin/run-x86-64', '/usr/bin/run-x86-32'] {
		stage_file(stage, extras, path, 0)!
	}
	stage_file(stage, extras, '/usr/share/vinix/x86-translation-smoke', 62)!
	guest := hwhost.build_program(host, '${root}/tests/x86-translation/vinix-guest', '${state}/guest', 'init', [])!
	outcome := hwhost.run_scenario(host, hwhost.Scenario{
		name:      'qemu-user-translation'
		arches:    ['aarch64']
		required:  ['HWTEST START qemu-user-translation', 'VINIX X86_64 TRANSLATION: PASS',
			'DYNAMIC-X86_64-PASS', 'DYNAMIC-I386-PASS', 'HWTEST PASS qemu-user-translation']
		forbidden: ['HWTEST FAIL qemu-user-translation']
		ending:    .poweroff
		timeout:   90
	}, hwhost.Run{
		kernel:     kernel
		guest:      guest
		extras:     extras
		state:      '${state}/boot'
		timeout:    90
		memory_mib: 2048
		keep:       true
	})
	println(hwhost.report(host.arch, outcome))
	if !outcome.passed { return error('QEMU user translators failed: ${outcome.reason}\n${outcome.tail.join('\n')}') }
}

fn main() {
	if os.args.len != 5 {
		eprintln('Usage: qemu-user-guest-runtime KERNEL TRANSLATION_STAGE ALPINE_MINIROOTFS NEW_STATE')
		exit(2)
	}
	qualify(os.abs_path(os.args[1]), os.abs_path(os.args[2]), os.abs_path(os.args[3]),
		os.abs_path(os.args[4])) or {
		eprintln(err)
		exit(1)
	}
}
