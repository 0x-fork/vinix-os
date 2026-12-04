// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov

module memory

pub fn malloc_packed_fallible(size u64) voidptr {
	return unsafe { C.malloc(size) }
}
