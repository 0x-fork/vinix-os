// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov

module klock

pub struct Lock {
mut:
	held bool
}

pub fn (mut guard Lock) acquire() {
	assert !guard.held, 'recursive lock acquisition'
	guard.held = true
}

pub fn (mut guard Lock) release() {
	assert guard.held, 'unlock without acquisition'
	guard.held = false
}
