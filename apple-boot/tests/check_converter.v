// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import boottools
import os

fn main() { exit(boottools.converter_cli(os.args[1..])) }
