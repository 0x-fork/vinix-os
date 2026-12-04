// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import javacacerts
import os

fn main() {
	exit(javacacerts.run(os.args[1..]))
}
