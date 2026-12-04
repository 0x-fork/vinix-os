// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import hwhost
import os

fn main() {
	replacement := os.getenv('VINIX_WARMBOOT_REPLACEMENT')
	mut binaries := []hwhost.RootBinary{}
	if replacement != '' {
		binaries << hwhost.RootBinary{source: replacement, path: 'boot/replacement.elf'}
	}
	mut reload_markers := [
		'HWTEST START reload',
		'WARMBOOT TEST permissions, invalid ELF, unload and empty execute passed',
		'WARMBOOT TEST staged replacement and arena reuse passed',
		'WARMBOOT: CPUs parked and DMA stopped; entering replacement',
		'WARMBOOT PASS replacement ARM64 kernel reached its own page tables',
		'WARMBOOT TEST replacement on all four CPUs, round 1',
		'WARMBOOT TEST replacement on all four CPUs, round 2',
		'HWTEST PASS reload',
	]
	if os.getenv('VINIX_WARMBOOT_REQUIRE_RESERVES') == '1' {
		reload_markers << 'WARMBOOT TEST both replacement arenas reserved'
	}
	suite := hwhost.Suite{
		name:      'warmboot'
		guest:     'tests/warmboot/guest.v'
		binaries: binaries
		programs: [hwhost.Program{source: 'tools/kernel-reload/main.v', path: 'bin/vinix-kernel-reload'}]
		scenarios: [hwhost.Scenario{
			name:     'entry'
			about:    'transfer to a second ARM64 kernel entry in one firmware boot'
			arches:   ['aarch64']
			cmdline:  'vinix.warmboot_selftest=1'
			qemu:     ['-smp', '1']
			required: [
				'WARMBOOT START resident ARM64 kernel',
				'WARMBOOT PASS replacement ARM64 kernel reached its own page tables',
				'HWTEST START entry',
				'HWTEST PASS entry',
			]
			ending:   .running
			timeout:  60
		}, hwhost.Scenario{
			name: 'display-dma'
			about: 'retire the DCP and PIODMA mappings while preserving inherited DART tables'
			arches: ['aarch64']
			cmdline: 'vinix.dcp_handoff_selftest=1'
			qemu: ['-smp', '1']
			required: [
				'WARMBOOT PASS display DMA retirement preserved inherited tables and scanout',
				'HWTEST START display-dma',
				'HWTEST PASS display-dma',
			]
			ending: .running
			timeout: 60
		}, hwhost.Scenario{
			name: 'reload'
			about: 'stage a file from PID 1 and start a replacement four-CPU kernel twice without reset'
			arches: ['aarch64']
			disks: [hwhost.Disk{
				name: 'round.img'
				size_mib: 16
				header: 'WARMBOOT'
				prefill: [hwhost.DiskPattern{offset: 512, length: 1, seed: 48}]
			}]
			disk_bytes: [hwhost.DiskBytes{disk: 'round.img', offset: 512, text: '2'}]
			qemu: [
				'-drive', 'if=none,id=round,format=raw,file={state}/round.img',
				'-device', 'virtio-blk-device,drive=round',
				'-netdev', 'user,id=warmnet', '-device', 'virtio-net-device,netdev=warmnet',
			]
			required: reload_markers
			ending: .running
			timeout: 120
		}]
	}
	exit(hwhost.run_suite(suite, os.args[1..], @FILE))
}
