// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov

module sched

pub fn yield(_ bool) { panic('UAT wait entered the non-returning scheduler path') }
