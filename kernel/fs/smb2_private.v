// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module fs

// Raw options include a password. Neither initial mounts nor remounts may
// preserve them in permanent mount records or publish them through procfs.
fn (_ &SMB2FS) mount_options_private() bool {
	return true
}
