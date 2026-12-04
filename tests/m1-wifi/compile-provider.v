// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
import os
import wifihost

fn main() { wifihost.run_generator(os.args[1..], false) }
