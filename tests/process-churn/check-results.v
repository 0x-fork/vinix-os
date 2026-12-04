// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import churncheck
import os

fn main() { exit(churncheck.run(os.args[1..])) }
