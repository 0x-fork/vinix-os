// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
import verifiedhost
import os

fn main() { exit(verifiedhost.cli('root-runtime', os.args[1..])) }
