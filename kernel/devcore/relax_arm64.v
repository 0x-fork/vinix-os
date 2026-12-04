// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov

module devcore

// What a CPU does between two looks at a register it is waiting on.
pub fn relax() {
	asm volatile aarch64 {
		yield
		; ; ; memory
	}
}
