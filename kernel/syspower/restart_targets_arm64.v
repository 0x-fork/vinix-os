// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module syspower

import aarch64.cpu
import aarch64.wdt
import apple.ans
import apple.bootvolume
import devcore
import devicetree
import errno
import fs
import katomic
import lib
import pagecache
import security

fn publish_restart_targets() {
	if cpu.on_apple_hardware() && (wdt.present() || devicetree.is_apple_adt()) {
		fs.sysfs_attribute('power/restart_targets', 0o644, show_restart_targets,
			store_restart_target, unsafe { nil })
	}
}

fn show_restart_targets(_ voidptr, mut text lib.Text) {
	text.add(if bootvolume.available() { 'macos vinix\n' } else { 'unavailable\n' })
}

fn store_restart_target(_ voidptr, data &u8, length u64) u64 {
	if !security.permitted(security.system_reboot) { return errno.eperm }
	target := fs.sysfs_word(data, length)
	if target != 'macos' && target != 'vinix' { return errno.einval }
	if !bootvolume.available() { return errno.enodev }
	for !katomic.cas(mut &syspower_transition, transition_idle, transition_shutdown) {
		devcore.sleep_ms(100)
	}
	defer { katomic.store(mut &syspower_transition, transition_idle) }
	if !pagecache.sync_all() || !ans.flush() { return errno.eio }
	selection := bootvolume.select_next(target == 'macos') or { return errno.eio }
	// carry_out returns only before a restart if the devices could not be
	// prepared for shutdown. Cancel our firmware selection in that case.
	if !carry_out(.restart) {
		bootvolume.cancel(selection)
	}
	return errno.eio
}
