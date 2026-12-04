// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import cachekey
import json2
import net.urllib
import os
import sourcecommand

const branch = 'snapshot/v3.22'
const cached_branch = 'snapshot_v3.22'
const repositories = ['main', 'community']

fn invoke(builder string, proof string, name string, env map[string]string, status int,
	diagnostic string, extracted bool) !sourcecommand.Output {
	result := sourcecommand.capture([builder], env, 300, 256 * 1024, unsafe { nil })!
	os.write_file(os.join_path(proof, name + '.json'), json2.encode(result))!
	if result.status != status || !result.stderr.contains(diagnostic)
		|| result.stdout.contains('  extracting ') != extracted {
		return error('${name}: unexpected exit ${result.status}: ${result.stderr}')
	}
	return result
}

fn cache_index(repository string) string {
	return '${cached_branch}_${repository}_APKINDEX.tar.gz'
}

fn layer_paths(build string) []string {
	return ['staging', 'resolved-packages.txt', '.staging-cache-key'].map(os.join_path(build, it))
}

fn assert_stage(build string, expected string) ! {
	if cachekey.content_key(layer_paths(build), false)! != expected
		|| os.ls(build)!.any(it.starts_with('.alpine-firefox.')) {
		return error('the published Firefox stage or its companions changed, or scratch remains')
	}
}

fn legacy_control(name string) bool {
	return name in ['.trigger', '.post-install', '.post-upgrade', '.post-deinstall', '.pre-deinstall']
		|| name.starts_with('.SIGN.RSA.')
}

fn collect_links(root string, relative string, mut groups map[string][]string) ! {
	path := os.join_path(root, relative)
	info := os.lstat(path)!
	match info.get_filetype() {
		.directory {
			mut children := os.ls(path)!
			children.sort()
			for child in children {
				collect_links(root, os.join_path(relative, child), mut groups)!
			}
		}
		.regular {
			if info.nlink > 1 { groups['${info.dev}:${info.inode}'] << '${info.nlink} ${relative}' }
		}
		else {}
	}
}

fn hard_links(path string) ![]string {
	mut groups := map[string][]string{}
	collect_links(path, '', mut groups)!
	mut ordered := groups.values().map(it.join('\n'))
	ordered.sort()
	return ordered
}

fn check_restore(original string, restored string) ! {
	if cachekey.content_key([original], false)! != cachekey.content_key([restored], false)! {
		return error('restored Firefox evidence differs in paths, modes, links or bytes')
	}
	links := hard_links(original)!
	if links.len == 0 || links != hard_links(restored)! {
		return error('restored Firefox evidence differs in hard-link groups')
	}
	println('PASS restored Firefox evidence preserves all paths, modes, bytes and ${links.len} hard-link groups')
}

fn compare_legacy(legacy string, production string) ! {
	old_stage := os.join_path(legacy, 'staging')
	new_stage := os.join_path(production, 'staging')
	mut expected := os.ls(old_stage)!.filter(!legacy_control(it))
	expected.sort()
	mut actual := os.ls(new_stage)!
	actual.sort()
	if expected != actual { return error('authenticated stage contains different top-level paths') }
	for name in actual {
		old := os.join_path(old_stage, name)
		new := os.join_path(new_stage, name)
		if cachekey.content_key([old], false)! != cachekey.content_key([new], false)! {
			return error('authenticated stage differs from the historical stage under ${name}')
		}
	}
	links := hard_links(new_stage)!
	if links.len == 0 || links != hard_links(old_stage)! {
		return error('authenticated stage did not preserve the historical hard-link groups')
	}
	println('PASS historical stage reproduced with ${links.len} hard-link groups after omitting APK control files')
}

fn qualify(builder string, architecture string, legacy string, production string, state string) ! {
	if architecture !in ['aarch64', 'x86_64'] { return error('unknown Firefox architecture') }
	compare_legacy(legacy, production)!
	os.mkdir(state)!
	build := os.join_path(state, 'build with spaces')
	cache := os.join_path(build, 'downloads')
	mirror := os.join_path(state, 'mirror with spaces')
	os.mkdir_all(cache)!
	os.mkdir(os.join_path(build, 'staging'))!
	os.write_file(os.join_path(build, 'staging', 'legacy-stage'), 'unsigned stage')!
	os.cp(os.join_path(legacy, '.staging-cache-key'), os.join_path(build, '.staging-cache-key'))!
	os.write_file(os.join_path(build, 'resolved-packages.txt'), 'legacy package list')!
	for repository in repositories {
		os.write_file(os.join_path(cache, '${cached_branch}_${repository}_APKINDEX'),
			'legacy unpacked index')!
	}
	mut env := os.environ()
	env['VINIX_ARCH'] = architecture
	env['VINIX_FIREFOX_BUILD_DIR'] = build
	env['VINIX_FIREFOX_PACKAGE'] = 'firefox-esr'
	env['ALPINE_BRANCH'] = branch
	env['ALPINE_MIRROR'] = 'file://${mirror.split('/').map(urllib.path_escape(it)).join('/')}'
	before := cachekey.content_key(layer_paths(build), false)!
	legacy_cache := cachekey.content_key([cache], false)!
	invoke(builder, state, 'legacy-cache-offline', env, 37, 'curl: (37)', false)!
	assert_stage(build, before)!
	if cachekey.content_key([cache], false)! != legacy_cache {
		return error('unsigned-cache refusal modified the cache')
	}

	selection := os.read_file(os.join_path(production, 'resolved-packages.txt'))!
	if selection != os.read_file(os.join_path(legacy, 'resolved-packages.txt'))! {
		return error('authenticated selection differs from the historical package list')
	}
	for repository in repositories {
		path := os.join_path(mirror, branch, repository, architecture)
		os.mkdir_all(path)!
		os.cp(os.join_path(production, 'downloads', 'v3.22_${repository}_APKINDEX.tar.gz'),
			os.join_path(path, 'APKINDEX.tar.gz'))!
	}
	packages := selection.split_into_lines()
	if packages.len < 2 { return error('expected at least two Firefox APKs') }
	for item in packages {
		repository, archive := item.split_once('\t') or { return error('invalid package row') }
		if repository !in repositories || archive != os.file_name(archive) || !archive.ends_with('.apk') {
			return error('invalid package path')
		}
		os.cp(os.join_path(production, 'downloads', archive),
			os.join_path(mirror, branch, repository, architecture, archive))!
	}
	verified := 'verified ${packages.len} selected Alpine packages'
	cold := invoke(builder, state, 'cold-cache', env, 0, '', true)!
	if !cold.stdout.contains(verified) || !cold.stdout.contains('fetching ${branch}/main')
		|| os.read_file(os.join_path(build, 'resolved-packages.txt'))! != selection
		|| os.exists(os.join_path(build, 'staging', 'legacy-stage')) {
		return error('cold build did not replace the legacy stage using the configured branch')
	}
	expected := cachekey.content_key(layer_paths(build), false)!
	initial_cache := cachekey.content_key([cache], false)!
	println('PASS cold signed build under the configured branch replaced the unsigned legacy stage')

	index := os.join_path(cache, cache_index('community'))
	index_bytes := os.read_bytes(index)!
	mut damaged_index := index_bytes.clone()
	damaged_index[damaged_index.len - 24] ^= 1
	os.write_file_array(index, damaged_index)!
	invoke(builder, state, 'damaged-index', env, 1, 'Alpine index RSA signature verification failed', false)!
	assert_stage(build, expected)!
	if os.read_bytes(index)! != damaged_index { return error('rejected index was replaced') }
	os.write_file_array(index, index_bytes)!

	_, first := packages[0].split_once('\t') or { return error('invalid first APK') }
	_, last := packages.last().split_once('\t') or { return error('invalid last APK') }
	apkg := os.join_path(cache, last)
	saved := os.read_bytes(apkg)!
	os.cp(os.join_path(cache, first), apkg)!
	invoke(builder, state, 'substituted-final-apk', env, 1, '${last}: APK control digest differs', false)!
	assert_stage(build, expected)!
	mut damaged_apk := saved.clone()
	damaged_apk[damaged_apk.len - 9] ^= 1
	os.write_file_array(apkg, damaged_apk)!
	invoke(builder, state, 'damaged-final-apk', env, 1, '${last}: APK payload SHA-256 mismatch', false)!
	assert_stage(build, expected)!
	if os.read_bytes(apkg)! != damaged_apk { return error('rejected APK was replaced') }
	os.write_file_array(apkg, saved)!
	println('PASS damaged signed index, substituted final APK and altered final payload were refused before extraction')

	$if macos {
		selection_path := os.join_path(build, 'resolved-packages.txt')
		staged_path := os.join_path(build, 'staging')
		os.write_file(selection_path, 'previous selection\n')!
		prior := cachekey.content_key(layer_paths(build), false)!
		os.rm(index)!
		os.rm(apkg)!
		prior_cache := cachekey.content_key([cache], false)!
		if os.exec(['chflags', 'uchg', staged_path]).exit_code != 0 {
			return error('could not protect the published stage')
		}
		defer { os.exec(['chflags', 'nouchg', staged_path]) }
		invoke(builder, state, 'publish-refusal', env, 1, 'could not exchange ${staged_path}', true)!
		assert_stage(build, prior)!
		if cachekey.content_key([cache], false)! != prior_cache {
			return error('unsuccessful publication kept new downloads')
		}
		os.write_file_array(index, index_bytes)!
		os.write_file_array(apkg, saved)!
		println('PASS failed final exchange restored the prior stage, selection and complete download cache')
	}

	os.rename(mirror, mirror + '.offline')!
	warm := invoke(builder, state, 'warm-cache', env, 0, '', true)!
	if warm.stdout.contains('fetching') || warm.stdout.contains('downloading') || !warm.stdout.contains(verified) {
		return error('offline rebuild omitted verification or attempted a download')
	}
	assert_stage(build, expected)!
	if cachekey.content_key([cache], false)! != initial_cache {
		return error('offline rebuild changed the cache')
	}
	println('PASS complete signed download cache authenticated and rebuilt with the mirror unavailable')
}

fn main() {
	if os.args.len == 4 && os.args[1] == '--check-restore' {
		check_restore(os.real_path(os.args[2]), os.real_path(os.args[3])) or {
			eprintln(err)
			exit(1)
		}
		return
	}
	if os.args.len != 6 {
		eprintln('Usage: firefox-signed-layer BUILDER ARCH LEGACY_BUILD AUTHENTICATED_BUILD NEW_STATE')
		eprintln('       firefox-signed-layer --check-restore ORIGINAL RESTORED')
		exit(2)
	}
	qualify(os.real_path(os.args[1]), os.args[2], os.real_path(os.args[3]), os.real_path(os.args[4]),
		os.abs_path(os.args[5])) or {
		eprintln(err)
		exit(1)
	}
}
