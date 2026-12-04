// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov

module klock
pub struct Lock {}
pub fn (mut l Lock) acquire() {}
pub fn (mut l Lock) release() {}
