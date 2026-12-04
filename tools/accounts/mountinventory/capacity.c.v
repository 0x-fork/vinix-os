// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module mountinventory

import os

#include <sys/statvfs.h>
#define vinix_mount_statvfs statvfs

struct C.vinix_mount_statvfs {
	f_bsize  u64
	f_frsize u64
	f_blocks u64
	f_bfree  u64
	f_bavail u64
	f_flag   u64
}

fn C.vinix_mount_statvfs(&char, &C.vinix_mount_statvfs) int

pub struct Capacity {
pub:
	version               int = 1
	allocation_unit_bytes u64
	total_bytes           u64
	free_bytes            u64
	available_bytes       u64
	read_only             bool
}

fn capacity_from_stats(unit u64, blocks u64, free u64, available u64, read_only bool) !Capacity {
	if unit == 0 || available > free || free > blocks || blocks > ~u64(0) / unit {
		return error('invalid or overflowing filesystem capacity counters')
	}
	return Capacity{
		allocation_unit_bytes: unit
		total_bytes:           blocks * unit
		free_bytes:            free * unit
		available_bytes:       available * unit
		read_only:             read_only
	}
}

fn validate_capacity_path(path string) ! {
	if path.len == 0 || path.contains_u8(0) {
		return error('expected a filesystem path')
	}
}

pub fn read_capacity(path string) !Capacity {
	validate_capacity_path(path)!
	mut stats := C.vinix_mount_statvfs{}
	if C.vinix_mount_statvfs(path.str, &stats) != 0 {
		return error('could not read filesystem capacity: ${os.last_error()}')
	}
	return capacity_report(&stats)
}

fn capacity_report(stats &C.vinix_mount_statvfs) !Capacity {
	unit := if stats.f_frsize > 0 { stats.f_frsize } else { stats.f_bsize }
	return capacity_from_stats(unit, stats.f_blocks, stats.f_bfree, stats.f_bavail,
		stats.f_flag & u64(C.ST_RDONLY) != 0)
}
