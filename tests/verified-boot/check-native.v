// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
import verifiedhost

fn main() {
	verifiedhost.native_contracts() or {
		eprintln(err)
		exit(1)
	}
}
