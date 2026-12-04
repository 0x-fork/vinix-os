// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
import os
import nativehost

fn main() { exit(nativehost.command('environment', os.args[1..])) }
