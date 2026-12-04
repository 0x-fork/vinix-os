// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
import bundlehost as bh
import lwjglpatch
import os

fn patch(root string) ! {
	core := os.join_path(root, 'libraries/org/lwjgl/lwjgl')
	mut versions := os.ls(core)!
	versions.sort()
	mut found := false
	mut changed := false
	for version in versions {
		jar := os.join_path(core, version, 'lwjgl-' + version + '-natives-linux-arm64.jar')
		if !os.is_file(jar) { continue }
		found = true
		if lwjglpatch.patch_jar(jar) or { return error(jar + ': ' + err.msg()) } {
			changed = true
			println('  patched ' + jar[root.len + 1..])
		}
	}
	if !found { return bh.ArgumentError{ message: 'no LWJGL ARM64 core native was staged' } }
	if !changed { println('  LWJGL ARM64 core native already patched') }
}

fn main() {
	options := bh.parse(os.args[1..], [], [], 1, 'Usage: patch-lwjgl-aarch64 GAME_ROOT') or {
		eprintln(err)
		exit(2)
	}
	patch(os.real_path(options.positional[0])) or {
		eprintln(err)
		exit(if err is bh.ArgumentError { 2 } else { 1 })
	}
}
