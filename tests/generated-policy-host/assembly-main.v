// SPDX-License-Identifier: GPL-2.0-only
// Copyright (c) 2026 Alexander Medvednikov
module main

import os
import policyhost

fn main() { exit(policyhost.command(os.args[1..], 'assembly')) }
