// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov

module memory

import aarch64.cpu

fn slab_cpu_number() u64 {
	ints := cpu.interrupt_toggle(false)
	number := xnu_heap_cpu_number()
	cpu.interrupt_toggle(ints)
	return number
}
