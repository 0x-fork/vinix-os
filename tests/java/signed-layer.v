// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import alpinelayertest
import os

fn main() {
	exit(alpinelayertest.run('java', os.args[1..]))
}
