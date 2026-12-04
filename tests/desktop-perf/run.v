// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
@[has_globals]
module main

import os
import perfrunner

fn main() { exit(perfrunner.cli(os.args[1..], os.real_path(@DIR + '/../..'), @DIR, '')) }
