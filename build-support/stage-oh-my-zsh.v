// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import crypto.sha256
import json2
import ohmyzshprovenance
import os
import sourcecommand

const default_commit = 'c6e66edee824d83e84473ec666917b58323630df'
const default_archive_sha256 = '200d79c1fa0784107cd897db96c7823ecae4cec332026a7f4471568fc59db519'
const archive_limit = 16 * 1024 * 1024
const shell_config = '# Oh My Zsh is installed in the base Vinix image, so an interactive Zsh shell
# is ready without downloading or installing anything in the guest.
export ZSH="$HOME/.oh-my-zsh"
ZSH_THEME="robbyrussell"
plugins=()

source "$ZSH/oh-my-zsh.sh"
'

fn C.mkdtemp(&char) &char

fn private_directory(parent string) !string {
	mut pattern := (os.join_path(parent, '.oh-my-zsh.XXXXXX') + '\x00').bytes()
	if isnil(C.mkdtemp(pattern.data)) { return os.error_posix() }
	return pattern.bytestr().all_before('\x00')
}

fn command(argv []string) ! {
	reply := sourcecommand.capture(argv, os.environ(), 120, 64 * 1024, unsafe { nil })!
	if reply.status != 0 { return error('${argv[0]} failed: ${reply.stderr.trim_space()}') }
}

fn read_regular(path string, limit int) ![]u8 {
	info := os.lstat(path)!
	if info.get_filetype() != .regular || info.size == 0 || info.size > u64(limit) {
		return error('expected a bounded regular file: ${path}')
	}
	mut file := os.open(path)!
	defer { file.close() }
	data := file.read_bytes(limit + 1)
	if u64(data.len) != info.size { return error('file changed while reading: ${path}') }
	return data
}

fn snapshot_archive(cache string, mirror string, digest string, work string) !string {
	snapshot := os.join_path(work, 'source.tar.gz')
	mut fetch_directory := ''
	defer { if fetch_directory != '' { os.rmdir_all(fetch_directory) or {} } }
	mut archive := cache
	if _ := os.lstat(cache) {
	} else {
		if err.code() != C.ENOENT { return err }
		fetch_directory = private_directory(os.dir(cache))!
		archive = os.join_path(fetch_directory, 'source.tar.gz')
		command(['curl', '-fLsS', '--retry', '3', '--max-time', '110', '--max-filesize',
			archive_limit.str(), '--output', archive, '--', mirror])!
	}
	data := read_regular(archive, archive_limit)!
	if sha256.sum(data).hex() != digest { return error('Oh My Zsh archive checksum mismatch') }
	// Extraction reads the same bytes that were hashed, from an exclusive workspace.
	os.write_file_array(snapshot, data)!
	if fetch_directory != '' {
		os.write_file_array(archive, data)!
		os.link(archive, cache) or {
			// Another build may have populated the shared cache while this one fetched.
			if err.code() != C.EEXIST { return err }
		}
	}
	return snapshot
}

fn replace_source(source string, target string) ! {
	if item := os.lstat(target) {
		if item.get_filetype() == .directory {
			os.rmdir_all(target)!
		} else {
			os.rm(target)!
		}
	} else {
		if err.code() != C.ENOENT { return err }
	}
	os.rename(source, target)!
}

fn install(path string, data []u8, mode int) ! {
	os.mkdir_all(os.dir(path))!
	os.write_file_array(path, data)!
	os.chmod(path, mode)!
}

fn stage(staging string, downloads string) ! {
	if staging == '' || os.real_path(staging) == '/' { return error('unsafe staging directory') }
	if !os.is_executable(staging + '/bin/zsh') || !os.is_readable(staging + '/etc/zsh/zprofile') {
		return error('the staged Zsh shell and profile are required')
	}
	commit := os.getenv_opt('OH_MY_ZSH_REF') or { default_commit }
	digest := os.getenv_opt('OH_MY_ZSH_SHA256') or { default_archive_sha256 }
	if !ohmyzshprovenance.valid_hex(commit, 40) {
		return error('OH_MY_ZSH_REF must be a lowercase Git commit ID')
	}
	if !ohmyzshprovenance.valid_hex(digest, 64) {
		return error('OH_MY_ZSH_SHA256 must be a SHA-256 digest')
	}
	url := ohmyzshprovenance.archive_url(commit)
	mirror := os.getenv_opt('OH_MY_ZSH_URL') or { url }
	root := os.join_path(staging, 'root')
	os.mkdir_all(root)!
	os.mkdir_all(downloads)!
	work := private_directory(root)!
	defer { os.rmdir_all(work) or {} }
	cache := os.join_path(downloads, 'oh-my-zsh-${commit}.tar.gz')
	archive := snapshot_archive(cache, mirror, digest, work)!
	source := os.join_path(work, 'source')
	os.mkdir(source, mode: 0o755)!
	command(['tar', '-xzf', archive, '--strip-components=1', '-C', source])!
	notice := read_regular(os.join_path(source, 'LICENSE.txt'), 128 * 1024)!
	entry := read_regular(os.join_path(source, 'oh-my-zsh.sh'), 128 * 1024)!
	receipt := ohmyzshprovenance.Source{
		format:            1
		commit:            commit
		archive_url:       url
		archive_sha256:    digest
		entrypoint_sha256: sha256.sum(entry).hex()
		license:           'MIT'
		license_sha256:    sha256.sum(notice).hex()
	}
	smoke := os.read_bytes(os.join_path(os.dir(@FILE), '..', 'tests', 'zsh', 'smoke.sh'))!
	replace_source(source, os.join_path(root, '.oh-my-zsh'))!
	install(os.join_path(root, '.zshrc'), shell_config.bytes(), 0o644)!
	install(os.join_path(root, 'zsh-smoke.sh'), smoke, 0o755)!
	install(staging + ohmyzshprovenance.notice_path, notice, 0o644)!
	install(staging + ohmyzshprovenance.receipt_path, (json2.encode(receipt) + '\n').bytes(), 0o644)!
}

fn main() {
	if os.args.len != 3 {
		eprintln('usage: stage-oh-my-zsh STAGING DOWNLOADS')
		exit(2)
	}
	stage(os.args[1], os.args[2]) or {
		eprintln('stage-oh-my-zsh: ${err}')
		exit(1)
	}
}
