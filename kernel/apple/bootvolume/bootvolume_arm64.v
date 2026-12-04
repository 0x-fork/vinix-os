// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
@[has_globals]
module bootvolume

import apple.bootvolume.nvram

__global (
	boot_flash    Flash
	macos_target  nvram.Target
	vinix_target  nvram.Target
	targets_ready bool
)

fn target_option(cmdline string, prefix string) ?nvram.Target {
	mut start := 0
	mut count := 0
	mut target := nvram.Target{}
	for end in 0 .. cmdline.len + 1 {
		if end < cmdline.len && cmdline[end] > ` ` { continue }
		if end - start > prefix.len {
			word := unsafe { tos(cmdline.str + start, end - start) }
			if word.starts_with(prefix) {
				value := unsafe { tos(word.str + prefix.len, word.len - prefix.len) }
				target = nvram.parse_target(value)?
				count++
			}
		}
		start = end + 1
	}
	if count != 1 { return none }
	return target
}

pub fn initialise(cmdline string) {
	macos := target_option(cmdline, 'vinix.boot_macos=') or { return }
	vinix := target_option(cmdline, 'vinix.boot_vinix=') or { return }
	if macos.value == vinix.value || !discover_flash(mut &boot_flash) { return }
	data := []u8{len: int(boot_flash.size)} @[freed]
	defer { unsafe { data.free() } }
	if !boot_flash.read(0, unsafe { &data[0] }, data.len) { return }
	_ = nvram.plan(data, unsafe { &macos }) or { return }
	_ = nvram.plan(data, unsafe { &vinix }) or { return }
	macos_target = macos
	vinix_target = vinix
	targets_ready = true
}

pub fn available() bool {
	return targets_ready
}

// The power transition owns the controller. Return the new record's state
// byte so a failed shutdown can cancel just the selection it created.
pub fn select_next(macos bool) ?int {
	if !available() { return none }
	target := if macos { macos_target } else { vinix_target }
	data := []u8{len: int(boot_flash.size)} @[freed]
	defer { unsafe { data.free() } }
	if !boot_flash.read(0, unsafe { &data[0] }, data.len) { return none }
	update := nvram.plan(data, unsafe { &target })?
	if update.already_selected { return -1 }
	entry := nvram.record(unsafe { &target })
	offset := u32(update.offset)
	// Publish the record only once its entire payload has been read back.
	// An interruption before the final state bit leaves no active variable.
	if !boot_flash.program(offset + 3, unsafe { &entry[3] }, entry.len - 3)
		|| !boot_flash.program(offset, unsafe { &entry[0] }, 2) {
		return none
	}
	if !boot_flash.program(offset + 2, unsafe { &entry[2] }, 1) {
		cancel(int(offset + 2))
		return none
	}
	return int(offset + 2)
}

pub fn cancel(state_offset int) {
	if state_offset < 0 { return }
	deleted := [u8(0x7c)]!
	if !boot_flash.program(u32(state_offset), unsafe { &deleted[0] }, 1) {
		print('apple-boot-volume: could not cancel the one-time startup disk\n')
	}
}
