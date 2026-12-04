// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import cachekey
import json2
import net.urllib
import os
import sourcecommand

const branch = 'snapshot/v3.21'
const repositories = ['main', 'community']

fn invoke(builder string, proof string, name string, env map[string]string, status int,
	diagnostic string, extracted bool) !sourcecommand.Output {
	result := sourcecommand.capture([builder], env, 480, 256 * 1024, unsafe { nil })!
	os.write_file(os.join_path(proof, name + '.json'), json2.encode(result))!
	if result.status != status || !result.stderr.contains(diagnostic)
		|| result.stdout.contains('  extracting ') != extracted {
		return error('${name}: unexpected exit ${result.status}: ${result.stderr}')
	}
	return result
}

fn collect_links(root string, relative string, mut groups map[string][]string) ! {
	path := os.join_path(root, relative)
	info := os.lstat(path)!
	match info.get_filetype() {
		.directory {
			for child in os.ls(path)! {
				collect_links(root, os.join_path(relative, child), mut groups)!
			}
		}
		.regular {
			if info.nlink > 1 { groups['${info.dev}:${info.inode}'] << '${info.nlink} ${relative}' }
		}
		else {}
	}
}

fn hard_links(root string) ![]string {
	mut groups := map[string][]string{}
	collect_links(root, '', mut groups)!
	mut ordered := groups.values().map(it.sorted().join('\n'))
	ordered.sort()
	return ordered
}

fn compare_tree(original string, replayed string) ! {
	if cachekey.content_key([original], false)! != cachekey.content_key([replayed], false)! {
		return error('Chromium tree differs in paths, modes, links or bytes')
	}
	links := hard_links(original)!
	if links.len == 0 || links != hard_links(replayed)! {
		return error('Chromium tree differs in hard-link groups')
	}
	println('PASS Chromium tree preserves paths, modes, bytes and ${links.len} hard-link groups')
}

fn output_key(build string) !string {
	return cachekey.content_key(['staging', 'packages', '.staging-cache-key'].map(os.join_path(build, it)),
		false)
}

fn assert_unchanged(build string, stage_key string, cache_key string) ! {
	if output_key(build)! != stage_key || cachekey.content_key([build + '/downloads'], false)! != cache_key
		|| os.ls(build)!.any(it.starts_with('.alpine-chromium.')) {
		return error('the Chromium build changed its prior output or kept private scratch')
	}
}

fn qualify(builder string, legacy string, production string, state string) ! {
	compare_tree(legacy + '/staging', production + '/staging')!
	selection := os.read_file(production + '/packages')!
	if selection != os.read_file(legacy + '/packages')! {
		return error('authenticated Chromium selection differs from the historical selection')
	}
	os.mkdir(state)!
	work := state + '/scratch'
	build := work + '/build with spaces'
	cache := build + '/downloads'
	mirror := work + '/mirror with spaces'
	os.mkdir_all(cache)!
	defer { os.rmdir_all(work) or {} }
	os.mkdir(build + '/staging')!
	os.write_file(build + '/staging/legacy-stage', 'prior stage')!
	os.write_file(build + '/packages', 'prior selection\n')!
	os.write_file(build + '/.staging-cache-key', 'prior cache key\n')!
	for repository in repositories {
		os.write_file('${cache}/snapshot_v3.21_${repository}_APKINDEX', 'unpacked index only')!
	}
	mut env := os.environ()
	env['VINIX_CHROMIUM_BUILD_DIR'] = build
	env['ALPINE_BRANCH'] = branch
	env['ALPINE_MIRROR'] = 'file://${mirror.split('/').map(urllib.path_escape(it)).join('/')}'
	prior := output_key(build)!
	prior_cache := cachekey.content_key([cache], false)!
	invoke(builder, state, 'unsigned-cache-offline', env, 1, 'curl:', false)!
	assert_unchanged(build, prior, prior_cache)!
	println('PASS unsigned legacy index cache refused with the mirror unavailable')

	for repository in repositories {
		path := '${mirror}/${branch}/${repository}/aarch64'
		os.mkdir_all(path)!
		os.symlink('${production}/downloads/v3.21_${repository}_APKINDEX.tar.gz', path + '/APKINDEX.tar.gz')!
	}
	packages := selection.split_into_lines()
	if packages.len < 2 { return error('expected at least two Chromium APKs') }
	for item in packages {
		repository, archive := item.split_once('\t') or { return error('invalid package row') }
		if repository !in repositories || archive != os.file_name(archive) || !archive.ends_with('.apk') {
			return error('invalid package path')
		}
		os.symlink('${production}/downloads/${archive}', '${mirror}/${branch}/${repository}/aarch64/${archive}')!
	}
	verified := 'verified ${packages.len} selected Alpine packages'
	cold := invoke(builder, state, 'cold-cache', env, 0, '', true)!
	if !cold.stdout.contains(verified) || !cold.stdout.contains('fetching main signed index')
		|| os.read_file(build + '/packages')! != selection || os.exists(build + '/staging/legacy-stage') {
		return error('cold Chromium build did not use the configured branch')
	}
	expected := output_key(build)!
	initial_cache := cachekey.content_key([cache], false)!
	println('PASS configured branch and cold signed cache reproduced the package selection')

	index := cache + '/snapshot_v3.21_community_APKINDEX.tar.gz'
	index_bytes := os.read_bytes(index)!
	mut damaged_index := index_bytes.clone()
	damaged_index[damaged_index.len - 24] ^= 1
	os.write_file_array(index, damaged_index)!
	damaged_cache := cachekey.content_key([cache], false)!
	invoke(builder, state, 'damaged-index', env, 1, 'RSA signature verification failed', false)!
	assert_unchanged(build, expected, damaged_cache)!
	os.write_file_array(index, index_bytes)!

	_, first := packages[0].split_once('\t') or { return error('invalid first APK') }
	_, last := packages.last().split_once('\t') or { return error('invalid last APK') }
	apk := '${cache}/${last}'
	saved := os.read_bytes(apk)!
	os.cp('${cache}/${first}', apk)!
	substituted_cache := cachekey.content_key([cache], false)!
	invoke(builder, state, 'substituted-final-apk', env, 1, '${last}: APK control digest differs', false)!
	assert_unchanged(build, expected, substituted_cache)!
	mut damaged_apk := saved.clone()
	damaged_apk[damaged_apk.len - 9] ^= 1
	os.write_file_array(apk, damaged_apk)!
	altered_cache := cachekey.content_key([cache], false)!
	invoke(builder, state, 'damaged-final-payload', env, 1, '${last}: APK payload SHA-256 mismatch', false)!
	assert_unchanged(build, expected, altered_cache)!
	os.write_file_array(apk, saved)!
	println('PASS altered index, substituted last APK and damaged last payload refused before extraction')

	$if macos {
		os.write_file(build + '/packages', 'previous selection\n')!
		protected := output_key(build)!
		os.rm(index)!
		os.rm(apk)!
		before_rollback := cachekey.content_key([cache], false)!
		os.exec_opt(['chflags', 'uchg', build + '/staging'])!
		{
			defer { os.exec(['chflags', 'nouchg', build + '/staging']) }
			invoke(builder, state, 'publication-refusal', env, 1, 'could not exchange', true)!
			assert_unchanged(build, protected, before_rollback)!
		}
		os.write_file_array(index, index_bytes)!
		os.write_file_array(apk, saved)!
		println('PASS failed publication restored the previous selection and cached inputs')
	}

	os.rename(mirror, mirror + '.offline')!
	warm := invoke(builder, state, 'signed-cache-offline', env, 0, '', true)!
	if warm.stdout.contains('fetching') || warm.stdout.contains('downloading') || !warm.stdout.contains(verified) {
		return error('offline Chromium build did not authenticate its cached inputs')
	}
	assert_unchanged(build, expected, initial_cache)!
	println('PASS offline signed replay reproduced all staged files and the receipt')
}

fn main() {
	if os.args.len == 4 && os.args[1] == '--compare-tree' {
		compare_tree(os.args[2], os.args[3]) or {
			eprintln(err)
			exit(1)
		}
		return
	}
	if os.args.len != 5 {
		eprintln('Usage: chromium-signed-layer BUILDER LEGACY_BUILD AUTHENTICATED_BUILD NEW_STATE')
		eprintln('       chromium-signed-layer --compare-tree ORIGINAL RESTORED')
		exit(2)
	}
	qualify(os.real_path(os.args[1]), os.real_path(os.args[2]), os.real_path(os.args[3]),
		os.abs_path(os.args[4])) or {
		eprintln(err)
		exit(1)
	}
}
