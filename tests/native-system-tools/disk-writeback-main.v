// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import os
import systemhost

fn main() { exit(systemhost.command('disk-writeback', os.args[1..])) }
