// SPDX-License-Identifier: GPL-2.0-only
// Linux NTsync interface and semantics adapted for Vinix in V.
// Reference: Linux 9d6d8bdd5ad5f97fc1894cdf89a6aeb3184d49d3,
// include/uapi/linux/ntsync.h and drivers/misc/ntsync.c.
// Original Linux driver: Copyright (C) 2024 Elizabeth Figura
// <zfigura@codeweavers.com>. See docs/ntsync.md for provenance and limits.
module ntsync

fn C.__builtin_alloca(uint) voidptr

// Linux NTsync UAPI. All fields have fixed widths, including the two user
// addresses in WaitArgs; the layout is identical on native ARM64 and amd64.
const create_sem = u64(0x40084e80)
const sem_release = u64(0xc0044e81)
const wait_any = u64(0xc0284e82)
const wait_all = u64(0xc0284e83)
const create_mutex = u64(0x40084e84)
const mutex_unlock = u64(0xc0084e85)
const mutex_kill = u64(0x40044e86)
const create_event = u64(0x40084e87)
const event_set = u64(0x80044e88)
const event_reset = u64(0x80044e89)
const event_pulse = u64(0x80044e8a)
const sem_read = u64(0x80084e8b)
const mutex_read = u64(0x80084e8c)
const event_read = u64(0x80084e8d)
const wait_realtime = u32(1)
const max_wait_count = 64
const max_wait_objects = max_wait_count + 1

struct SemArgs {
mut:
	count u32
	max   u32
}

struct MutexArgs {
mut:
	owner u32
	count u32
}

struct EventArgs {
mut:
	manual   u32
	signaled u32
}

struct WaitArgs {
mut:
	timeout u64
	objs    u64
	count   u32
	index   u32
	flags   u32
	owner   u32
	alert   u32
	pad     u32
}
