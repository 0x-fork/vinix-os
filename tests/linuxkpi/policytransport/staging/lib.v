// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov

module lib
import policytransport
@[noreturn]
pub fn kpanic(_frame voidptr, message &char) { policytransport.fatal(message) }
