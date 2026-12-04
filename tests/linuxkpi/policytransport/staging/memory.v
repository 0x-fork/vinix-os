// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov

module memory
import policytransport
pub fn user_address_limit() u64 { return policytransport.geometry() }
