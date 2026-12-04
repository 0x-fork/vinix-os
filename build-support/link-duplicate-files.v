// SPDX-License-Identifier: GPL-2.0-only
// Copyright (c) 2026 Alexander Medvednikov
module main

import os
import tarlink

fn main() { exit(tarlink.run(os.args[1..])) }
