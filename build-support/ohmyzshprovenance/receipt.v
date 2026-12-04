// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module ohmyzshprovenance

import crypto.sha256
import json2

pub const receipt_path = '/usr/share/vinix/provenance/oh-my-zsh.json'
pub const notice_path = '/usr/share/licenses/oh-my-zsh/LICENSE.txt'
pub const entrypoint_path = '/root/.oh-my-zsh/oh-my-zsh.sh'
pub const source_notice_path = '/root/.oh-my-zsh/LICENSE.txt'
pub const max_receipt_bytes = 4096

pub struct Source {
pub:
	format            int    @[required]
	commit            string @[required]
	archive_url       string @[required]
	archive_sha256    string @[required]
	entrypoint_sha256 string @[required]
	license           string @[required]
	license_sha256    string @[required]
}

pub struct Layer {
pub:
	receipt_sha256 string
	source         Source
}

pub fn archive_url(commit string) string {
	return 'https://github.com/ohmyzsh/ohmyzsh/archive/${commit}.tar.gz'
}

pub fn valid_hex(text string, length int) bool {
	if text.len != length { return false }
	for value in text {
		if !(value >= `0` && value <= `9`) && !(value >= `a` && value <= `f`) { return false }
	}
	return true
}

pub fn match_image(text string, files map[string]string) !Layer {
	if text.len == 0 || text.len > max_receipt_bytes {
		return error('invalid Oh My Zsh receipt size')
	}
	source := json2.decode[Source](text, strict: true)!
	if source.format != 1 || !valid_hex(source.commit, 40) || source.archive_url != archive_url(source.commit)
		|| !valid_hex(source.archive_sha256, 64) || !valid_hex(source.entrypoint_sha256, 64)
		|| source.license != 'MIT' || !valid_hex(source.license_sha256, 64) {
		return error('invalid Oh My Zsh source receipt')
	}
	if files[entrypoint_path] != source.entrypoint_sha256 {
		return error('Oh My Zsh startup script differs from its source receipt')
	}
	if files[notice_path] != source.license_sha256 || files[source_notice_path] != source.license_sha256 {
		return error('Oh My Zsh license differs from its source receipt')
	}
	return Layer{sha256.hexhash(text), source}
}
