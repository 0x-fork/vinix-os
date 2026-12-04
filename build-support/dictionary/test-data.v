// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
@[has_globals]
module main
import dictionaryfixture
fn main() { dictionaryfixture.run() or { eprintln(err); exit(1) } }
