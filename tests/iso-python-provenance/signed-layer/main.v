// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import cachekey
import json2
import net.urllib
import os
import sourcecommand

const repositories = ['main', 'community']

fn invoke(builder string, proof string, name string, env map[string]string, succeeds bool,
	diagnostic string, extracts bool) !string {
	result := sourcecommand.capture([builder], env, 300, 256 * 1024, unsafe { nil })!
	os.write_file(os.join_path(proof, name + '.json'), json2.encode(result))!
	if (result.status == 0) != succeeds || !result.stderr.contains(diagnostic)
		|| result.stdout.contains('  extracting ') != extracts {
		return error('${name}: unexpected exit ${result.status}: ${result.stderr}')
	}
	return result.stdout
}

fn stage_key(build string) !string {
	return cachekey.content_key([build + '/staging', build + '/resolved-packages.txt'], false)
}

fn expect_unchanged(build string, expected string) ! {
	if stage_key(build)! != expected || os.ls(build)!.any(it.starts_with('.alpine-python.')) {
		return error('the prior stage or selection changed, or private scratch remains')
	}
}

fn replay_key(build string) !string {
	// The native smoke sidecar captures a private C build path. Its executable
	// and all runtime files must be identical on replay.
	return cachekey.content_key(['staging/usr', 'staging/lib', 'staging/etc', 'staging/root/python3-smoke',
		'resolved-packages.txt'].map(os.join_path(build, it)), false)
}

fn mirror_inputs(architecture string, production string, mirror string, packages []string) ! {
	for repository in repositories {
		path := '${mirror}/${repository}/${architecture}'
		os.mkdir_all(path)!
		os.cp('${production}/downloads/${repository}_APKINDEX.tar.gz', path + '/APKINDEX.tar.gz')!
	}
	for line in packages {
		repository, name := line.split_once('\t') or { return error('invalid selected package row') }
		if repository !in repositories || name != os.file_name(name) || !name.ends_with('.apk') {
			return error('invalid selected package path')
		}
		os.cp('${production}/downloads/${name}', '${mirror}/${repository}/${architecture}/${name}')!
	}
}

fn qualify(builder string, architecture string, production string, state string) ! {
	if architecture !in ['aarch64', 'x86_64'] { return error('unknown Python architecture') }
	os.mkdir(state)!
	build := state + '/build with spaces'
	cache := build + '/downloads'
	mirror := state + '/mirror with spaces'
	os.mkdir_all(cache)!
	os.mkdir(build + '/staging')!
	os.write_file(build + '/staging/legacy-stage', 'previous unsigned stage')!
	os.write_file(build + '/resolved-packages.txt', 'previous unsigned selection\n')!
	for repository in repositories {
		os.write_file('${cache}/${repository}_APKINDEX', 'legacy unpacked index')!
	}
	mut env := os.environ()
	env['VINIX_ARCH'] = architecture
	env['VINIX_PYTHON_BUILD_DIR'] = build
	env['ALPINE_MIRROR'] = 'file://${mirror.split('/').map(urllib.path_escape(it)).join('/')}'
	previous := stage_key(build)!
	legacy_cache := cachekey.content_key([cache], false)!
	invoke(builder, state, 'unsigned-cache-offline', env, false, 'curl: (37)', false)!
	expect_unchanged(build, previous)!
	if cachekey.content_key([cache], false)! != legacy_cache {
		return error('unsigned-cache refusal modified the cache')
	}
	println('PASS unsigned cache refused before extraction with its mirror unavailable')

	selection := os.read_file(production + '/resolved-packages.txt')!
	packages := selection.split_into_lines()
	if packages.len != 15 { return error('expected the 15 curated Python APKs') }
	mirror_inputs(architecture, production, mirror, packages)!
	verified := 'verified ${packages.len} selected Alpine packages'
	cold := invoke(builder, state, 'cold-cache', env, true, '', true)!
	if !cold.contains(verified) || os.read_file(build + '/resolved-packages.txt')! != selection
		|| os.exists(build + '/staging/legacy-stage') || !os.is_executable(build + '/staging/usr/bin/python3')
		|| os.is_link(build + '/staging/usr/bin/python3') {
		return error('cold build did not replace the legacy stage with the complete authenticated selection')
	}
	for name in os.ls(build + '/staging')! {
		if name.starts_with('.') { return error('unexpected root APK control file: ${name}') }
	}
	stable := stage_key(build)!
	replay := replay_key(build)!
	initial_cache := cachekey.content_key([cache], false)!

	index := cache + '/community_APKINDEX.tar.gz'
	index_bytes := os.read_bytes(index)!
	mut damaged_index := index_bytes.clone()
	damaged_index[damaged_index.len - 24] ^= 1
	os.write_file_array(index, damaged_index)!
	invoke(builder, state, 'damaged-index', env, false, 'Alpine index RSA signature verification failed', false)!
	expect_unchanged(build, stable)!
	if os.read_bytes(index)! != damaged_index { return error('rejected index was replaced') }
	os.write_file_array(index, index_bytes)!

	_, first := packages[0].split_once('\t') or { return error('invalid first package') }
	_, last := packages.last().split_once('\t') or { return error('invalid final package') }
	final_archive := '${cache}/${last}'
	saved := os.read_bytes(final_archive)!
	os.cp('${cache}/${first}', final_archive)!
	invoke(builder, state, 'substituted-final-apk', env, false, '${last}: APK control digest differs', false)!
	expect_unchanged(build, stable)!
	mut damaged_apk := saved.clone()
	damaged_apk[damaged_apk.len - 9] ^= 1
	os.write_file_array(final_archive, damaged_apk)!
	invoke(builder, state, 'damaged-final-apk', env, false, '${last}: APK payload SHA-256 mismatch', false)!
	expect_unchanged(build, stable)!
	if os.read_bytes(final_archive)! != damaged_apk { return error('rejected APK was replaced') }
	os.write_file_array(final_archive, saved)!
	println('PASS damaged signed index, substituted final APK and altered payload refused before extraction')

	$if macos {
		staging := build + '/staging'
		os.write_file(build + '/resolved-packages.txt', 'previous selection\n')!
		prior := stage_key(build)!
		os.rm(index)!
		os.rm(final_archive)!
		prior_cache := cachekey.content_key([cache], false)!
		if os.exec(['chflags', 'uchg', staging]).exit_code != 0 { return error('could not protect the prior stage') }
		defer { os.exec(['chflags', 'nouchg', staging]) }
		invoke(builder, state, 'publish-refusal', env, false, 'could not exchange ${staging}', true)!
		expect_unchanged(build, prior)!
		if cachekey.content_key([cache], false)! != prior_cache { return error('failed publication retained downloads') }
		os.write_file_array(index, index_bytes)!
		os.write_file_array(final_archive, saved)!
		println('PASS failed stage exchange restored the prior selection and download cache')
	}

	os.rename(mirror, mirror + '.offline')!
	warm := invoke(builder, state, 'warm-cache', env, true, '', true)!
	if !warm.contains(verified) || warm.contains('downloading') || replay_key(build)! != replay
		|| cachekey.content_key([cache], false)! != initial_cache {
		return error('offline rebuild did not reproduce the stage with the verified cache')
	}
	println('PASS cold and offline builds matched the staged runtime, receipt and selection')
}

fn main() {
	if os.args.len != 5 {
		eprintln('Usage: python-signed-layer BUILDER ARCH PRODUCTION_BUILD NEW_STATE')
		exit(2)
	}
	qualify(os.real_path(os.args[1]), os.args[2], os.real_path(os.args[3]), os.abs_path(os.args[4])) or {
		eprintln(err)
		exit(1)
	}
}
