// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
@[has_globals]
module security
__global pub host_securelevel int
pub fn securelevel() int { return host_securelevel }
