// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov

module eventstruct

import klock

pub struct Event {
pub mut:
	l klock.Lock
	generation u64
}
