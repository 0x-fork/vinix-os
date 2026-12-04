// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov

import os
import recoverycli

fn main() {
	recoverycli.run('recover_t6050_power', os.args[1..])
}
