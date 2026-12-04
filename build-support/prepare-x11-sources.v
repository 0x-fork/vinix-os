// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import json2
import os
import sourcecommand
import tools.packages.pkgcore

const max_archive_bytes = 16 * 1024 * 1024
const release_base = 'https://xorg.freedesktop.org/releases/individual'
const xorg_source = Source{
	name:           'xorg-server'
	version:        '21.1.16'
	category:       'xserver'
	archive_sha256: 'b14a116d2d805debc5b5b2aac505a279e69b217dae2fae2dfcb62400471a9970'
}
const sources = [
	xorg_source,
	Source{
		name:           'xf86-video-fbdev'
		version:        '0.5.1'
		category:       'driver'
		archive_sha256: '9c2bc0fb9af092804138e8d5cb5627cabf2919ef60f0d1544a95c4ac2047f387'
	},
]!

struct Source {
	name           string
	version        string
	category       string
	archive_sha256 string
}

struct SourceReceipt {
	name           string
	version        string
	archive_url    string
	archive_sha256 string
	license_path   string
	license_sha256 string
}

struct Receipt {
	format  int = 1
	sources []SourceReceipt
}

fn (source Source) archive_name() string {
	return '${source.name}-${source.version}.tar.xz'
}

fn (source Source) archive_url() string {
	return '${release_base}/${source.category}/${source.archive_name()}'
}

fn capture_archive(source Source, downloads string, archives string) !bool {
	name := source.archive_name()
	cache := os.join_path(downloads, name)
	snapshot := os.join_path(archives, name)
	mut fetched := false
	if _ := os.lstat(cache) {
		pkgcore.copy_file(cache, snapshot, 0, max_archive_bytes)!
	} else {
		if err.code() != C.ENOENT { return err }
		println('fetching ${source.archive_url()}')
		pkgcore.fetch(source.archive_url(), snapshot, max_archive_bytes, false, false)!
		fetched = true
	}
	if pkgcore.hash_file(snapshot)! != source.archive_sha256 {
		return error('X11 source archive SHA-256 mismatch: ${name}')
	}
	println('verified ${name}')
	return fetched
}

fn C.link(&char, &char) i32
fn C.mkdtemp(&char) &char

fn cache_archive(source Source, archives string, downloads string) ! {
	// Publish a separate verified copy with an exclusive name. This also works
	// when the download cache and private workspace are on different volumes.
	mut template := (os.join_path(downloads, '.x11-source.XXXXXX') + '\x00').bytes()
	if isnil(C.mkdtemp(template.data)) { return os.error_posix() }
	private := template.bytestr().all_before('\x00')
	defer { os.rmdir_all(private) or {} }
	name := source.archive_name()
	staged := os.join_path(private, name)
	pkgcore.copy_file(os.join_path(archives, name), staged, 0, max_archive_bytes)!
	if C.link(staged.str, os.join_path(downloads, name).str) != 0 {
		err := os.error_posix()
		if err.code() != C.EEXIST { return err }
	}
}

fn extract(archive string, destination string) ! {
	os.mkdir(destination)!
	output := sourcecommand.capture(['tar', '-xJf', archive, '--strip-components', '1', '-C',
		destination], os.environ(), 120, 64 * 1024, unsafe { nil })!
	if output.status != 0 { return error('extracting ${archive}: ${output.stderr.trim_space()}') }
}

fn prepare(downloads string, work string) ! {
	archives := os.join_path(work, 'archives')
	os.mkdir(archives)!
	mut fetched := []Source{}
	for source in sources {
		if capture_archive(source, downloads, archives)! { fetched << source }
	}
	// Do not extract any archive until both private snapshots pass their pins.
	notices := os.join_path(work, 'notices')
	os.mkdir(notices)!
	mut entries := []SourceReceipt{}
	for source in sources {
		destination := os.join_path(work, source.name)
		extract(os.join_path(archives, source.archive_name()), destination)!
		notice := os.join_path(notices, source.name)
		pkgcore.copy_file(os.join_path(destination, 'COPYING'), notice, 0, 128 * 1024)!
		entries << SourceReceipt{
			name:           source.name
			version:        source.version
			archive_url:    source.archive_url()
			archive_sha256: source.archive_sha256
			license_path:   '/usr/share/licenses/${source.name}/COPYING'
			license_sha256: pkgcore.hash_file(notice)!
		}
	}
	extract(os.join_path(archives, xorg_source.archive_name()), os.join_path(work, 'xvfb'))!
	for source in fetched {
		cache_archive(source, archives, downloads)!
	}
	os.write_file(os.join_path(work, 'x11-sources.json'), json2.encode(Receipt{ sources: entries }) + '\n')!
}

fn main() {
	if os.args.len != 3 {
		eprintln('usage: prepare-x11-sources DOWNLOADS PRIVATE_WORKSPACE')
		exit(2)
	}
	prepare(os.args[1], os.args[2]) or {
		eprintln('prepare-x11-sources: ${err}')
		exit(1)
	}
}
