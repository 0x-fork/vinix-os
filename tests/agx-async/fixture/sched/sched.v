// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov

module sched

pub fn reschedule() { panic('async path must not wait') }
