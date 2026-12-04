// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main
import guesthost
import os
fn main() { exit(guesthost.realtime_command(os.args[1..])) }
