// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
import storagehost

fn main() {
	storagehost.run() or {
		eprintln(err.msg())
		exit(1)
	}
}
