// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov

module resource
import stat
fn C.vinix_stack_alloc(usize) voidptr
pub interface Resource {
mut:
 stat stat.Stat
}
