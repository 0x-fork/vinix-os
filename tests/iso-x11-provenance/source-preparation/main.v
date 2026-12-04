// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import crypto.sha256
import json2
import os
import sourcecommand

const archive_names = ['xorg-server-21.1.16.tar.xz', 'xf86-video-fbdev-0.5.1.tar.xz']!
const previous_files = ['alpine-x11.json', 'alpine-x11-legacy-glx.json', 'x11-sources.json']!
const rejected = 'X11 source archive SHA-256 mismatch: xf86-video-fbdev-0.5.1.tar.xz'

struct Source {
	name           string
	version        string
	archive_url    string
	archive_sha256 string
	license_path   string
	license_sha256 string
}

struct Receipt {
	format  int
	sources []Source
}

fn run(executable string, args []string, environment map[string]string) !sourcecommand.Output {
	mut argv := [executable]
	argv << args
	return sourcecommand.capture(argv, environment, 120, 128 * 1024, unsafe { nil })
}

fn check_offline(tool string, inputs string, state string) ! {
	work := os.join_path(state, 'offline preparation')
	os.mkdir(work)!
	result := run(tool, [inputs, work], os.environ())!
	if result.status != 0 || result.stdout.contains('fetching') {
		return error('could not replay the private X11 source snapshots offline: ${result.stdout}${result.stderr}')
	}
	receipt := json2.decode[Receipt](os.read_file(os.join_path(work, 'x11-sources.json'))!)!
	if receipt.format != 1 || receipt.sources.len != archive_names.len {
		return error('offline source receipt does not cover both archives')
	}
	for i, name in archive_names {
		cached := os.read_bytes(os.join_path(inputs, name))!
		if os.read_bytes(os.join_path(work, 'archives', name))! != cached {
			return error('offline source snapshot differs from cache: ${name}')
		}
		component := name.all_before_last('-')
		source_root := name.all_before('.tar.xz')
		license := run('tar', ['-xJOf', os.join_path(inputs, name), '${source_root}/COPYING'], os.environ())!
		if license.status != 0 || license.stdout.len == 0
			|| os.read_file(os.join_path(work, 'notices', component))! != license.stdout
			|| os.read_file(os.join_path(work, component, 'COPYING'))! != license.stdout {
			return error('prepared source notice differs from archive: ${name}')
		}
		category := if component == 'xorg-server' { 'xserver' } else { 'driver' }
		expected := Source{
			name:           component
			version:        source_root.all_after_last('-')
			archive_url:    'https://xorg.freedesktop.org/releases/individual/${category}/${name}'
			archive_sha256: sha256.sum(cached).hex()
			license_path:   '/usr/share/licenses/${component}/COPYING'
			license_sha256: sha256.hexhash(license.stdout)
		}
		if receipt.sources[i] != expected {
			return error('offline source receipt differs from the source archive and notice: ${name}')
		}
	}
	xorg := os.read_file(os.join_path(work, 'xorg-server', 'COPYING'))!
	if os.read_file(os.join_path(work, 'xvfb', 'COPYING'))! != xorg {
		return error('lean Xvfb source differs from the Xorg archive')
	}
	println('offline source preparation and upstream COPYING files verified')
}

fn check_refusal(tool string, inputs string, state string, builders []string) ! {
	root := os.join_path(state, 'refused')
	downloads := os.join_path(root, 'downloads')
	os.mkdir_all(downloads)!
	os.cp(os.join_path(inputs, archive_names[0]), os.join_path(downloads, archive_names[0]))!
	damaged := os.join_path(downloads, archive_names[1])
	mut bytes := os.read_bytes(os.join_path(inputs, archive_names[1]))!
	bytes[bytes.len - 1] ^= 1
	os.write_file_array(damaged, bytes)!
	work := os.join_path(state, 'refused preparation')
	os.mkdir(work)!
	result := run(tool, [downloads, work], os.environ())!
	if result.status == 0 || !result.stderr.contains(rejected) || os.ls(work)! != ['archives'] {
		return error('invalid fbdev input must stop the helper before either archive is extracted')
	}
	stage := os.join_path(root, 'staging', 'usr', 'share', 'vinix', 'provenance')
	os.mkdir_all(stage)!
	for name in previous_files {
		os.write_file(os.join_path(stage, name), name)!
	}
	mut env := os.environ()
	env['VINIX_X11_BUILD_DIR'] = root
	userland := os.join_path(root, 'userland')
	for arch in ['aarch64', 'x86_64'] {
		os.mkdir_all(os.join_path(userland, 'usr', 'lib', 'gcc', '${arch}-alpine-linux-musl'))!
	}
	env['VINIX_USERLAND_STAGING'] = userland
	for builder in builders {
		failure := run(builder, [], env)!
		if failure.status == 0 || !failure.stderr.contains(rejected)
			|| os.ls(os.join_path(root, 'sysroot'))!.len != 0 {
			return error('production builder did not stop before sysroot extraction: ${failure.stdout}${failure.stderr}')
		}
		for name in previous_files {
			if os.read_file(os.join_path(stage, name))! != name {
				return error('production builder changed its previous stage on source refusal: ${name}')
			}
		}
		if os.ls(root)!.any(it.starts_with('.alpine-x11.')) || os.read_bytes(damaged)! != bytes {
			return error('production builder did not retain the cache and clean its private workspace')
		}
		println('${os.file_name(builder)} refused damaged fbdev source: ${sha256.sum(bytes).hex()}')
	}
}

fn qualify() ! {
	tool, inputs, state := os.args[1], os.args[2], os.args[3]
	os.mkdir(state)!
	check_offline(tool, inputs, state)!
	check_refusal(tool, inputs, state, os.args[4..])!
}

fn main() {
	if os.args.len != 6 {
		eprintln('usage: source-preparation PREPARE_TOOL DOWNLOADS NEW_STATE BUILD_AARCH64 BUILD_AMD64')
		exit(2)
	}
	qualify() or {
		eprintln(err)
		exit(1)
	}
}
