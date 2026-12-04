// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import diskhost
import os

fn main() { exit(diskhost.command('mapped', os.args[1..])) }
