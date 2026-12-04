// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov

module agxsubmission

import syncobj

pub struct SyncArray {
pub mut:
	count u32
	fences [64]&syncobj.DmaFence
}
