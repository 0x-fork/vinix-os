// SPDX-License-Identifier: GPL-2.0-or-later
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
	println('       alpine-resolve [--exact-packages] [--with-apk-identities] --signed-index REPOSITORY APKINDEX.tar.gz ALPINE_KEY.rsa.pub KEY_SHA256 [...] PACKAGE ...')
	println('Resolve an Alpine runtime dependency closure. Repeat an index option for each repository in search order.')
	println('--exact-packages selects only the named packages in request order.')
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

fn manifest(indexes []IndexArgument, requests []string, with_identities bool, exact bool) !string {
	mut packages := []alpinecore.Package{}
	for index in indexes {
		if index.signed {
			content := apkprovenance.read_signed_index(index.path, index.key, index.key_sha256)!
			packages << alpinecore.parse_text(content, index.repository)!
		} else {
			packages << alpinecore.parse_index(index.path, index.repository)!
		}
	}
	selected := if exact { alpinecore.select_exact(packages, requests)! } else { alpinecore.resolve(packages, requests)! }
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
	output := manifest(indexes, requests, with_identities, exact) or {
		eprintln(err)
		return 1
	}
	print(output)
	return 0
}

fn main() {
	exit(run(os.args[1..]))
}
