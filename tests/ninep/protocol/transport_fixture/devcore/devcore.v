// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov

module devcore

pub struct Device {}

pub const second = u64(1000000000)

pub struct Deadline {}

pub fn deadline(_ u64) Deadline { return Deadline{} }

pub fn (_ Deadline) expired() bool { return true }

pub fn relax() {}
