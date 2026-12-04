// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov

module dma

pub struct Buffer {
pub:
	virt  u64
	bus   u64
	bytes u64
}
