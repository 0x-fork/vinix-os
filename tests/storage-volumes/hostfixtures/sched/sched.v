// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
@[has_globals]
module sched
__global pub host_yield_hook = fn () {}
pub fn yield(_ bool) { host_yield_hook() }
