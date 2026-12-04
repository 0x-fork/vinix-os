// SPDX-License-Identifier: GPL-2.0-only
// Copyright (c) 2026 Alexander Medvednikov
import archivehost
import os
fn main() { archivehost.run('desktop', os.args[1..]) }
