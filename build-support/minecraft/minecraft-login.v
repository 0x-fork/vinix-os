// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
import minecraftnative
import os

fn main() { exit(minecraftnative.login_cli(os.args[1..])) }
