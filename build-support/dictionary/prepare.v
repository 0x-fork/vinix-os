// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
@[has_globals]
module main
import dictionarycore
import os
fn main() { exit(dictionarycore.cli(os.args[1..], os.real_path(@DIR + '/../..'))) }
