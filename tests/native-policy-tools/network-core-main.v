// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main
import nativepolicy
import os
fn main() { exit(nativepolicy.command(os.args[1..], "network-core")) }
