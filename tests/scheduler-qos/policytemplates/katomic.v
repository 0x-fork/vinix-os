// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov

module katomic
pub fn load[T](here &T) T { return *here }
pub fn store[T](mut here T, value T) { unsafe { C.memcpy(voidptr(here), &value, sizeof(T)) } }
