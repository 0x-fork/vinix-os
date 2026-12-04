// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module sshservice

$if !linux {
	pub fn run(args []string) ! {
		return error('managed OpenSSH service control is available on Vinix')
	}
}
