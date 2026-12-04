// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
import os
import systemhost
fn main() { exit(systemhost.command('virtio-ro', os.args[1..])) }
