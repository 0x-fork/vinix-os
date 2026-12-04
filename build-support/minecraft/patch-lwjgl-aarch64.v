// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
import lwjglpatch
import os

fn main() { exit(lwjglpatch.patch_cli(os.args[1..])) }
