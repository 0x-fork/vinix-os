// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import alpinecore
import apkprovenance
import os

struct IndexArgument {
	repository string
	path       string
	signed     bool
	key        string
	key_sha256 string
}

fn usage() {
	println('Usage: alpine-resolve [--exact-packages] --index REPOSITORY APKINDEX [--index REPOSITORY APKINDEX ...] PACKAGE ...')
	println('       alpine-resolve [--exact-packages] [--with-apk-identities] [--legacy-cache DIRECTORY] --signed-index REPOSITORY APKINDEX.tar.gz ALPINE_KEY.rsa.pub KEY_SHA256 [...] PACKAGE ...')
	println('Resolve an Alpine runtime dependency closure. Repeat an index option for each repository in search order.')
	println('--exact-packages selects only the named packages in request order.')
	println('--legacy-cache checks that unpacked indexes, when present, select the same packages and APK identities.')
}

fn index_argument(option string, values []string) !(IndexArgument, int) {
	name := option.all_before('=')
	signed := name == '--signed-index'
	separate_repository := option == name
	path_position := if separate_repository { 1 } else { 0 }
	count := path_position + if signed { 3 } else { 1 }
	if values.len < count || values[..count].any(it.starts_with('-')) {
		return error(if signed {
			'--signed-index requires REPOSITORY, APKINDEX.tar.gz, ALPINE_KEY.rsa.pub and KEY_SHA256'
		} else {
			'--index requires REPOSITORY and APKINDEX'
		})
	}
	return IndexArgument{
		repository: if separate_repository { values[0] } else { option.all_after('=') }
		path:       values[path_position]
		signed:     signed
		key:        if signed { values[path_position + 1] } else { '' }
		key_sha256: if signed { values[path_position + 2] } else { '' }
	}, count
}

fn select_packages(indexes []IndexArgument, requests []string, exact bool) ![]alpinecore.Package {
	mut packages := []alpinecore.Package{}
	for index in indexes {
		if index.signed {
			content := apkprovenance.read_signed_index(index.path, index.key, index.key_sha256)!
			packages << alpinecore.parse_text(content, index.repository)!
		} else {
			packages << alpinecore.parse_index(index.path, index.repository)!
		}
	}
	return if exact { alpinecore.select_exact(packages, requests)! } else { alpinecore.resolve(packages, requests)! }
}

fn check_legacy_selection(cache string, indexes []IndexArgument, requests []string, exact bool,
	selected []alpinecore.Package) ! {
	// Only the authenticated selection is emitted. Unpacked indexes can
	// preserve a previous selection during migration but confer no trust.
	mut previous_indexes := []IndexArgument{}
	for index in indexes {
		if index.repository !in ['main', 'community', 'testing'] {
			return error('invalid repository for legacy Alpine cache: ${index.repository}')
		}
		path := os.join_path(cache, '${index.repository}_APKINDEX')
		info := os.lstat(path) or {
			if err.code() == C.ENOENT { continue }
			return err
		}
		if info.get_filetype() != .regular || os.file_size(path) > 64 * 1024 * 1024 {
			return error('invalid unpacked Alpine cache index: ${path}')
		}
		previous_indexes << IndexArgument{ repository: index.repository, path: path }
	}
	if previous_indexes.len == 0 { return }
	if previous_indexes.len != indexes.len {
		return error('legacy Alpine cache is missing an unpacked index')
	}
	previous := select_packages(previous_indexes, requests, exact) or {
		return error('could not resolve the prior Alpine selection: ${err}')
	}
	if previous.len != selected.len { return error('signed Alpine indexes change the prior package selection') }
	for position, package in selected {
		old := previous[position]
		if old.name != package.name || old.version != package.version || old.repository != package.repository
			|| old.archive_identity != package.archive_identity {
			return error('signed Alpine indexes change the prior package selection for ${package.name}')
		}
	}
}

fn manifest(indexes []IndexArgument, requests []string, with_identities bool, exact bool,
	legacy_cache string) !string {
	selected := select_packages(indexes, requests, exact)!
	if legacy_cache != '' { check_legacy_selection(legacy_cache, indexes, requests, exact, selected)! }
	mut result := ''
	for package in selected {
		filename := '${package.name}-${package.version}.apk'
		result += if with_identities {
			apkprovenance.signed_package_row(package.repository, filename, package.archive_identity)!
		} else {
			'${package.repository}\t${filename}\n'
		}
	}
	return result
}

fn run(args []string) int {
	mut indexes := []IndexArgument{}
	mut requests := []string{}
	mut position := 0
	mut positional := false
	mut with_identities := false
	mut exact := false
	mut legacy_cache := ''
	for position < args.len {
		arg := args[position]
		position++
		if !positional && arg == '--' {
			positional = true
			continue
		}
		if !positional && arg in ['-h', '--help'] {
			usage()
			return 0
		}
		if !positional && arg == '--with-apk-identities' {
			if with_identities {
				eprintln('use --with-apk-identities once')
				return 2
			}
			with_identities = true
			continue
		}
		if !positional && arg == '--legacy-cache' {
			if legacy_cache != '' || position == args.len || args[position] == ''
				|| args[position].starts_with('-') {
				eprintln('use --legacy-cache DIRECTORY once')
				return 2
			}
			legacy_cache = args[position]
			position++
			continue
		}
		if !positional && arg == '--exact-packages' {
			if exact {
				eprintln('use --exact-packages once')
				return 2
			}
			exact = true
			continue
		}
		if !positional && arg.all_before('=') in ['--index', '--signed-index'] {
			index, consumed := index_argument(arg, args[position..]) or {
				eprintln(err)
				return 2
			}
			if indexes.len > 0 && indexes[0].signed != index.signed {
				eprintln('use either --signed-index or --index for every repository')
				return 2
			}
			indexes << index
			position += consumed
			continue
		}
		if !positional && arg.starts_with('-') {
			eprintln('unknown argument: ${arg}')
			return 2
		}
		requests << arg
	}
	if indexes.len == 0 || requests.len == 0 {
		eprintln('alpine-resolve requires at least one --index or --signed-index and one package')
		return 2
	}
	if with_identities && !indexes[0].signed {
		eprintln('--with-apk-identities requires signed indexes')
		return 2
	}
	if legacy_cache != '' && !indexes[0].signed {
		eprintln('--legacy-cache requires signed indexes')
		return 2
	}
	output := manifest(indexes, requests, with_identities, exact, legacy_cache) or {
		eprintln(err)
		return 1
	}
	print(output)
	return 0
}

fn main() {
	exit(run(os.args[1..]))
}
