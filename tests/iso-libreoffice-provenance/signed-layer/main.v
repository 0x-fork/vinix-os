// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import apkprovenance
import cachekey
import json2
import os
import sourcecommand

const branch = 'v3.22'
const index_repositories = ['main', 'community']

fn run_builder(builder string, state string, name string, env map[string]string, status int,
	diagnostic string, extract bool) !sourcecommand.Output {
	result := sourcecommand.capture([builder], env, 360, 128 * 1024, unsafe { nil })!
	os.write_file('${state}/${name}.json', json2.encode(result))!
	if result.status != status || !result.stderr.contains(diagnostic)
		|| result.stdout.contains('  extracting ') != extract {
		return error('${name}: unexpected builder status ${result.status}: ${result.stderr}')
	}
	return result
}

fn stage_key(build string) !string {
	return cachekey.content_key(['staging', 'packages', '.staging-cache-key'].map(os.join_path(build,
		it)), false)
}

fn reject(builder string, state string, build string, name string, env map[string]string, status int,
	diagnostic string, extracts bool) ! {
	before := stage_key(build)!
	cache := cachekey.content_key([build + '/downloads'], false)!
	run_builder(builder, state, name, env, status, diagnostic, extracts)!
	if stage_key(build)! != before || cachekey.content_key([build + '/downloads'], false)! != cache
		|| os.ls(build)!.any(it.starts_with('.alpine-libreoffice.')) {
		return error('${name}: refused build changed its published outputs, cache or private workspace')
	}
}

fn check_success(result sourcecommand.Output, packages int) ! {
	if !result.stdout.contains('verified ${packages} selected Alpine packages')
		|| result.stdout.contains('fetching ') || result.stdout.contains('downloading ') {
		return error('offline build did not authenticate all cached Alpine packages')
	}
}

fn qualify(builder string, retained string, state string) ! {
	os.mkdir(state)!
	build := state + '/build with spaces'
	downloads := build + '/downloads'
	os.mkdir_all(downloads)!
	os.mkdir(build + '/staging')!
	os.write_file(build + '/staging/legacy-stage', 'previous stage\n')!
	os.write_file(build + '/packages', 'previous selection\n')!
	os.write_file(build + '/.staging-cache-key', 'previous cache key\n')!
	selection := os.read_file(retained + '/packages')!
	mut packages := []string{}
	for line in selection.split_into_lines() {
		repository, name := line.split_once('\t') or { return error('invalid retained package row') }
		if repository !in index_repositories || name != os.file_name(name) || !name.ends_with('.apk') {
			return error('invalid retained package path')
		}
		packages << name
		os.cp('${retained}/downloads/${name}', '${downloads}/${name}')!
	}
	if packages.len < 2 { return error('expected at least two retained APKs') }
	for repository in index_repositories {
		name := '${branch}_${repository}_APKINDEX'
		os.cp('${retained}/downloads/${name}', '${downloads}/${name}')!
	}
	mut env := os.environ()
	env['VINIX_LIBREOFFICE_BUILD_DIR'] = build
	env['ALPINE_BRANCH'] = branch
	env['ALPINE_MIRROR'] = 'file:///nonexistent-vinix-libreoffice-fixture'
	reject(builder, state, build, 'unsigned-cache', env, 37, 'curl: (37)', false)!
	for repository in index_repositories {
		name := '${repository}_APKINDEX.tar.gz'
		os.cp('${retained}/downloads/${name}', '${downloads}/${name}')!
	}

	legacy := '${downloads}/${branch}_community_APKINDEX'
	legacy_bytes := os.read_bytes(legacy)!
	os.write_file(legacy, 'different unpacked index')!
	reject(builder, state, build, 'changed-selection', env, 1, 'differs from the prior', false)!
	os.write_file_array(legacy, legacy_bytes)!
	result := run_builder(builder, state, 'migrate-cache', env, 0, '', true)!
	check_success(result, packages.len)!
	if os.read_file(build + '/packages')! != selection || os.exists(build + '/staging/legacy-stage') {
		return error('migration did not reproduce the retained package selection')
	}
	println('PASS migrated and authenticated all ${packages.len} historical packages offline')
	expected := stage_key(build)!

	index := '${downloads}/${branch}_community_APKINDEX.tar.gz'
	index_bytes := os.read_bytes(index)!
	mut damaged_index := index_bytes.clone()
	damaged_index[damaged_index.len - 24] ^= 1
	os.write_file_array(index, damaged_index)!
	reject(builder, state, build, 'damaged-index', env, 1, 'RSA signature verification failed', false)!
	os.write_file_array(index, index_bytes)!
	last := packages.last()
	apk := '${downloads}/${last}'
	saved := os.read_bytes(apk)!
	os.cp('${downloads}/${packages[0]}', apk)!
	reject(builder, state, build, 'substituted-final-apk', env, 1, '${last}: APK control digest differs', false)!
	mut damaged_apk := saved.clone()
	damaged_apk[damaged_apk.len - 9] ^= 1
	os.write_file_array(apk, damaged_apk)!
	reject(builder, state, build, 'damaged-final-payload', env, 1, '${last}: APK payload SHA-256 mismatch', false)!
	os.write_file_array(apk, saved)!
	println('PASS unsigned and modified inputs were refused before extraction without changing the prior stage or cache')

	$if macos {
		os.write_file(build + '/packages', 'previous selection\n')!
		os.exec_opt(['chflags', 'uchg', build + '/staging'])!
		{
			defer { os.exec(['chflags', 'nouchg', build + '/staging']) }
			reject(builder, state, build, 'publication-refusal', env, 1, 'staging', true)!
		}
		os.write_file(build + '/packages', selection)!
		println('PASS failed publication kept the protected prior stage and restored its package list')
	}

	warm := run_builder(builder, state, 'signed-cache-offline', env, 0, '', true)!
	check_success(warm, packages.len)!
	if stage_key(build)! != expected || !os.is_file(build + '/staging' + apkprovenance.libreoffice_receipt_path) {
		return error('offline replay changed the stage, package list or receipt')
	}
	println('PASS branch-specific signed cache reproduced the complete stage offline')
}

fn main() {
	if os.args.len != 4 {
		eprintln('Usage: libreoffice-signed-layer BUILDER RETAINED_BUILD NEW_STATE')
		exit(2)
	}
	qualify(os.abs_path(os.args[1]), os.abs_path(os.args[2]), os.abs_path(os.args[3])) or {
		eprintln(err)
		exit(1)
	}
}
