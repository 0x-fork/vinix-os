// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import alpinecore
import apkprovenance
import os
import sourcecommand

const index_name = 'x11-community-APKINDEX.tar.gz'
const max_cached_input = 64 * 1024 * 1024
const community_packages = ['libxfont2', 'libxfont2-dev', 'libxcvt', 'libxcvt-dev', 'xclock', 'xinit',
	'xauth', 'xmodmap', 'xrdb', 'xset', 'xorg-server-common', 'freeglut', 'freeglut-dev', 'mesa-demos',
	'mesa-utils']

fn x11_community_key(arch string) !(string, string) {
	return match arch {
		'aarch64' { '616ae350', 'd11f6b21c61b4274e182eb888883a8ba8acdbf820dcc7a6d82a7d9fc2fd2836d' }
		'x86_64' { '6165ee59', '207e4696d3c05f7cb05966aee557307151f1f00217af4143c1bcaf33b8df733f' }
		else { return error('unsupported X11 architecture: ${arch}') }
	}
}

fn fetch_input(cache string, destination string, repository string) !bool {
	name := os.file_name(destination)
	stored := os.join_path(cache, name)
	if info := os.lstat(stored) {
		if info.get_filetype() != .regular || os.file_size(stored) > max_cached_input {
			return error('invalid X11 community cache file: ${stored}')
		}
		os.cp(stored, destination)!
		return false
	} else {
		if err.code() != C.ENOENT { return err }
	}
	remote := if name == index_name { 'APKINDEX.tar.gz' } else { name }
	result := sourcecommand.capture(['curl', '-fsSL', '--retry', '3', '--max-filesize',
		max_cached_input.str(), '-o', destination, '--', '${repository}/${remote}'], os.environ(),
		300, 64 * 1024, unsafe { nil })!
	if result.status != 0 { return error('fetching ${remote}: ${result.stderr.trim_space()}') }
	return true
}

fn check_legacy_selection(cache string, selected []alpinecore.Package) ! {
	legacy := os.join_path(cache, 'community_APKINDEX')
	info := os.lstat(legacy) or {
		if err.code() == C.ENOENT { return }
		return err
	}
	if info.get_filetype() != .regular || os.file_size(legacy) > max_cached_input {
		return error('invalid unpacked X11 community index: ${legacy}')
	}
	// The unpacked cache constrains migration. Only the signed index supplies
	// the archives and identities used for extraction.
	previous := alpinecore.select_exact(alpinecore.parse_index(legacy, 'community')!,
		community_packages)!
	for i, package in selected {
		if package.version != previous[i].version || package.archive_identity != previous[i].archive_identity {
			return error('signed X11 community index changes the cached selection for ${package.name}')
		}
	}
}

fn publish_verified_inputs(cache string, archives string, downloaded []string) ! {
	if downloaded.len == 0 { return }
	// Copy before publication so cache entries can't change the private
	// snapshots that the build still needs for provenance.
	mut template := (os.join_path(cache, '.x11-community.XXXXXX') + '\x00').bytes()
	if isnil(C.mkdtemp(template.data)) { return os.error_posix() }
	work := template.bytestr().all_before('\x00')
	defer { os.rmdir_all(work) or {} }
	for name in downloaded {
		private := os.join_path(work, name)
		os.cp(os.join_path(archives, name), private)!
		destination := os.join_path(cache, name)
		if C.link(&char(private.str), &char(destination.str)) != 0 {
			err := os.error_posix()
			if err.code() != C.EEXIST { return err }
		}
	}
}

fn C.link(&char, &char) i32

fn C.mkdtemp(&char) &char

fn prepare(arch string, repository string, cache string, work string) ! {
	key_id, key_sha256 := x11_community_key(arch)!
	key := '${os.dir(@FILE)}/alpine-keys/alpine-devel@lists.alpinelinux.org-${key_id}.rsa.pub'
	archives := os.join_path(work, 'archives')
	os.mkdir(archives)!
	index := os.join_path(archives, index_name)
	fetched_index := fetch_input(cache, index, repository)!
	text := apkprovenance.read_signed_index(index, key, key_sha256)!
	packages := alpinecore.select_exact(alpinecore.parse_text(text, 'community')!, community_packages)!
	check_legacy_selection(cache, packages)!
	mut manifest := ''
	mut identities := ''
	mut downloaded := []string{}
	for package in packages {
		name := '${package.name}-${package.version}.apk'
		identities += apkprovenance.signed_package_row('community', name, package.archive_identity)!
		manifest += 'community\t${name}\n'
		if fetch_input(cache, os.join_path(archives, name), repository)! { downloaded << name }
	}
	signed_selection := os.join_path(work, 'package-identities')
	os.write_file(signed_selection, identities)!
	count := apkprovenance.verify_packages(arch, signed_selection, archives, os.join_path(work, 'payloads'),
		key, key_sha256)!
	if fetched_index { downloaded << index_name }
	publish_verified_inputs(cache, archives, downloaded)!
	os.write_file(os.join_path(work, 'packages'), manifest)!
	println('verified ${count} Alpine X11 community packages for ${arch}')
}

fn main() {
	if os.args.len != 5 {
		eprintln('usage: prepare-x11-community-alpine ARCH COMMUNITY_REPOSITORY DOWNLOADS PRIVATE_WORKSPACE')
		exit(2)
	}
	prepare(os.args[1], os.args[2].trim_right('/'), os.args[3], os.args[4]) or {
		eprintln('prepare-x11-community-alpine: ${err}')
		exit(1)
	}
}
