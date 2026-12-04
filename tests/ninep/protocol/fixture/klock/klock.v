// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov

module klock

pub struct Lock {
pub mut:
	held bool
}

pub fn (mut l Lock) acquire() {
	assert !l.held
	l.held = true
}

pub fn (mut l Lock) release() {
	assert l.held
	l.held = false
}

pub fn (mut l Lock) test_and_acquire() bool {
	if l.held { return false }
	l.acquire()
	return true
}
