// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module nvme

import memory

fn map_doorbells(phys u64, size u64, strides u64) bool {
	if strides > 15 { return false }
	stride := u64(4) << strides
	// SQ0, CQ0, SQ1, CQ1: the final register occupies four bytes, not
	// a whole trailing stride. Map touched pages without the stride gaps.
	end := page_size + 3 * stride + 4
	if end > size || phys > u64(-1) - end { return false }
	mut previous := u64(-1)
	for index := u64(0); index < 4; index++ {
		address := phys + page_size + index * stride
		page := address & ~u64(0xfff)
		if page == previous { continue }
		if memory.map_mmio(address, 4) == 0 { return false }
		previous = page
	}
	return true
}
