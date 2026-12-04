// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import guardcore
import os

fn main() { exit(guardcore.run(os.args[1..], 'accounting')) }
