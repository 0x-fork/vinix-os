// SPDX-License-Identifier: GPL-2.0-only
// Copyright (c) 2026 Alexander Medvednikov
module main

import dockerimage
import os

fn main() { exit(dockerimage.run(os.args[1..])) }
