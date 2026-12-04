// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov

module main

#include <stdio.h>
fn C.puts(&char) i32

fn main() { C.puts(c'Hello from Alpine GCC on Vinix/amd64!') }
