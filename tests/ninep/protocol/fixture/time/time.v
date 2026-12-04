// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov

module time

pub struct TimeSpec {
pub mut:
	tv_sec  i64
	tv_nsec i64
}
