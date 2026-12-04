// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import hwhost
import os

fn run() ! {
	if os.args.len != 5 || os.args[1] !in ['aarch64', 'x86_64'] {
		return error('usage: run aarch64|x86_64 KERNEL VINIX_VOLUME NEW_STATE_DIR')
	}
	root := hwhost.find_root(@FILE)!
	arch := os.args[1]
	host := hwhost.find_host(root, arch, '')!
	kernel, volume, state := os.abs_path(os.args[2]), os.abs_path(os.args[3]), os.abs_path(os.args[4])
	os.mkdir(state, mode: 0o700)!
	stage := hwhost.build_extras(host, hwhost.Suite{
		module_paths: ['.', 'tools/accounts']
		programs:     [hwhost.Program{ source: 'tools/accounts/admin.v', path: 'usr/bin/vinix-admin' }]
		binaries:     [hwhost.RootBinary{ source: volume, path: 'usr/sbin/vinix-volume' }]
	}, state + '/tools')!
	guest := hwhost.build_program(host, os.dir(@FILE) + '/guest.v', state + '/guest', 'init', [])!
	mut disks := [hwhost.Disk{ name: 'health.raw', size_mib: 8, untouched: true }]
	mut qemu := ['-drive', 'file={state}/health.raw,if=none,format=raw,id=health']
	if arch == 'aarch64' {
		qemu << ['-device', 'virtio-blk-device,drive=health']
	} else {
		qemu << ['-device', 'ide-hd,drive=health,bus=ide.0']
		disks << hwhost.Disk{ name: 'warning.raw', size_mib: 8, untouched: true }
		qemu << ['-drive', 'file={state}/warning.raw,if=none,format=raw,id=warning', '-device',
			'nvme,drive=warning,serial=VINIXHEALTHPRIVATE,smart_critical_warning=8']
	}
	outcome := hwhost.run_scenario(host, hwhost.Scenario{
		name:      'block-health-json'
		about:     'device health JSON, permissions and privacy'
		arches:    [arch]
		qemu:      qemu
		disks:     disks
		required:  ['HWTEST START block-health-json', 'HWTEST PASS block-health-json']
		forbidden: ['HWTEST FAIL block-health-json']
		ending:    .running
	}, hwhost.Run{ kernel: kernel, guest: guest, extras: stage, state: state + '/boot', timeout: 220 })
	if !outcome.passed { return error('${outcome.reason}\n${outcome.tail.join('\n')}') }
	println('HWTEST PASS block-health-json (${arch}). Evidence in ${outcome.state}')
}

fn main() {
	run() or {
		eprintln(err)
		exit(1)
	}
}
