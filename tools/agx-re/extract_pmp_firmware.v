// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov

module main

import imageextract
import os

fn main() { imageextract.run('extract_pmp_firmware', os.args) }
