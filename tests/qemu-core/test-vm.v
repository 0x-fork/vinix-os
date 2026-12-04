// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
@[has_globals]
module main

import os
import vmfixture

fn main() { exit(vmfixture.cli(os.args[1..])) }
