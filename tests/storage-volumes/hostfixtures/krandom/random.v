// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
@[has_globals]
module krandom

pub __global entropy_ready = true

pub fn fill(buffer voidptr, count u64, allow_insecure bool) bool {
	if !entropy_ready || allow_insecure { return false }
	unsafe { C.memset(buffer, 0xa5, count) }
	return true
}
