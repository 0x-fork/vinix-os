// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov

module cpu

import rawtscspy

pub fn rdtsc() u64 { return rawtscspy.read() }
