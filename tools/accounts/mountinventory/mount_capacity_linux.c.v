// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module mountinventory

import os
import time

#include <fcntl.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#include <sys/syscall.h>
#include <unistd.h>
#define vinix_mount_fstatvfs fstatvfs

struct C.statx {
	stx_mask      u32
	stx_dev_major u32
	stx_dev_minor u32
}

@[c: 'syscall']
fn C.vinix_mount_statx_syscall(i64, ...) i64

@[c: 'open']
fn C.vinix_mount_open(&char, int, ...int) int

@[c: 'close']
fn C.vinix_mount_close(int) int

fn C.vinix_mount_fstatvfs(int, &C.vinix_mount_statvfs) int

// Older musl headers reserve stx_mnt_id rather than naming the field.
const statx_mount_id_offset = 0x90
const statx_mount_id_mask = u32(0x1000)

struct MountIdentity {
	id           u64
	device_major u64
	device_minor u64
}

fn descriptor_mount_identity(fd int) !MountIdentity {
	mut info := C.statx{}
	if C.vinix_mount_statx_syscall(i64(C.SYS_statx), i32(fd), c'', i32(C.AT_EMPTY_PATH),
		statx_mount_id_mask, &info) != 0 || info.stx_mask & statx_mount_id_mask == 0 {
		return error('could not verify the filesystem mount identity')
	}
	id := unsafe { *(&u64(u64(&info) + statx_mount_id_offset)) }
	if id == 0 { return error('could not verify the filesystem mount identity') }
	return MountIdentity{id, u64(info.stx_dev_major), u64(info.stx_dev_minor)}
}

fn descriptor_capacity(fd int) !Capacity {
	mut stats := C.vinix_mount_statvfs{}
	if C.vinix_mount_fstatvfs(fd, &stats) != 0 {
		return error('could not read filesystem capacity: ${os.last_error()}')
	}
	return capacity_report(&stats)
}

fn measure_mount(mount Mount) MountCapacity {
	unavailable := MountCapacity{ mount: mount, status: .unavailable }
	path := decode_mount_path(mount.mount_point) or { return unavailable }
	fd := C.vinix_mount_open(path.str, C.O_PATH | C.O_CLOEXEC)
	if fd < 0 { return unavailable }
	defer { C.vinix_mount_close(fd) }
	identity := descriptor_mount_identity(fd) or { return unavailable }
	if identity != (MountIdentity{mount.id, mount.device_major, mount.device_minor}) {
		return MountCapacity{ mount: mount, status: .different_mount }
	}
	capacity := descriptor_capacity(fd) or { return unavailable }
	return MountCapacity{ mount: mount, status: .measured, capacity: capacity }
}

fn read_capacity_interval(path string, seconds int) !CapacityInterval {
	first := C.vinix_mount_open(path.str, C.O_PATH | C.O_CLOEXEC)
	if first < 0 { return error('could not open the filesystem path: ${os.last_error()}') }
	defer { C.vinix_mount_close(first) }
	initial_mount := descriptor_mount_identity(first)!
	before := descriptor_capacity(first)!
	started := time.sys_mono_now()
	time.sleep(seconds * time.second)
	// Resolve the path again under the caller's permissions while the
	// original descriptor still pins the first mount.
	last := C.vinix_mount_open(path.str, C.O_PATH | C.O_CLOEXEC)
	if last < 0 { return error('could not reopen the filesystem path: ${os.last_error()}') }
	defer { C.vinix_mount_close(last) }
	if descriptor_mount_identity(last)! != initial_mount {
		return error('filesystem mount changed during capacity sampling')
	}
	after := descriptor_capacity(last)!
	return capacity_interval_report(CapacitySample{at_ns: started, capacity: before},
		CapacitySample{at_ns: time.sys_mono_now(), capacity: after})
}
