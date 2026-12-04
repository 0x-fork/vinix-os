// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov

module pgtable

pub const uat_pgsz = u64(0x4000)
pub const uat_pg_mask = uat_pgsz - 1
