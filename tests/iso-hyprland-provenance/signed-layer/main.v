// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import alpinecore
import cachekey
import json2
import net.urllib
import os
import sourcecommand

const repositories = ['main', 'community']
const selections = ['runtime-packages.txt', 'build-packages.txt']
const source_archive = 'aquamarine-v0.12.0.tar.gz'

fn output_key(build string) !string {
	return cachekey.content_key([selections[0], selections[1], 'staging'].map(os.join_path(build,
		it)), false)
}

fn run_builder(builder string, proof string, name string, env map[string]string, status int,
	diagnostic string, extracted bool) !string {
	result := sourcecommand.capture([builder], env, 360, 128 * 1024, unsafe { nil })!
	os.write_file('${proof}/${name}.json', json2.encode(result))!
	if result.status != status || !result.stderr.contains(diagnostic)
		|| result.stdout.contains('  extracting ') != extracted {
		return error('${name}: unexpected builder status ${result.status}: ${result.stderr}')
	}
	return result.stdout
}

fn reject(builder string, proof string, build string, name string, env map[string]string, status int,
	diagnostic string, extracted bool) ! {
	stage := output_key(build)!
	cache := cachekey.content_key([build + '/downloads'], false)!
	_ = run_builder(builder, proof, name, env, status, diagnostic, extracted)!
	if output_key(build)! != stage || cachekey.content_key([build + '/downloads'], false)! != cache
		|| os.ls(build)!.any(it.starts_with('.alpine-hyprland.')) {
		return error('${name}: refusal changed existing outputs, cache or scratch')
	}
}

fn retained_selection(retained string) !map[string]string {
	mut packages := map[string]string{}
	for selection in selections {
		for row in os.read_lines('${retained}/${selection}')! {
			repository, filename := row.split_once('\t') or { return error('invalid retained selection') }
			if repository !in repositories || filename != os.file_name(filename)
				|| !filename.ends_with('.apk') {
				return error('invalid retained package path')
			}
			if prior := packages[filename] {
				if prior != repository { return error('conflicting retained repositories for ${filename}') }
			}
			packages[filename] = repository
		}
	}
	return packages
}

fn activate_mirror(retained string, authenticated string, mirror string, packages map[string]string) ! {
	for repository in repositories {
		path := '${mirror}/${repository}/aarch64'
		os.mkdir_all(path)!
		os.symlink('${authenticated}/downloads/${repository}_APKINDEX.tar.gz', path + '/APKINDEX.tar.gz')!
	}
	for filename, repository in packages {
		os.symlink('${retained}/downloads/${filename}', '${mirror}/${repository}/aarch64/${filename}')!
	}
}

fn assert_selections(retained string, build string) ! {
	for selection in selections {
		if os.read_file(build + '/' + selection)! != os.read_file(retained + '/' + selection)! {
			return error('authenticated build changed ${selection}')
		}
	}
}

fn qualify(builder string, retained string, authenticated string, proof string) ! {
	assert_selections(retained, authenticated)!
	os.mkdir(proof)!
	build := proof + '/build'
	downloads := build + '/downloads'
	mirror := proof + '/signed mirror'
	os.mkdir_all(downloads)!
	os.mkdir(build + '/staging')!
	os.write_file(build + '/staging/legacy-stage', 'prior Hyprland stage\n')!
	for selection in selections {
		os.write_file(build + '/' + selection, 'prior selection\n')!
	}
	for repository in repositories {
		name := '${repository}_APKINDEX'
		os.cp('${retained}/downloads/${name}', '${downloads}/${name}')!
	}
	os.cp('${retained}/downloads/${source_archive}', '${downloads}/${source_archive}')!
	mut env := os.environ()
	env['VINIX_HYPRLAND_BUILD_DIR'] = build
	env['ALPINE_MIRROR'] = 'file://${mirror.split('/').map(urllib.path_escape(it)).join('/')}'
	env['NPROC'] = '4'
	reject(builder, proof, build, 'unsigned-cache', env, 37, 'curl: (37)', false)!
	packages := retained_selection(retained)!
	activate_mirror(retained, authenticated, mirror, packages)!

	// Change only the APK control identity, leaving the old closure and versions intact.
	legacy := downloads + '/community_APKINDEX'
	legacy_text := os.read_file(legacy)!
	prior_rows := alpinecore.parse_text(legacy_text, 'community')!
	hyprland := prior_rows.filter(it.name == 'hyprland')
	if hyprland.len != 1 || hyprland[0].archive_identity == '' {
		return error('expected the historical Hyprland APK identity')
	}
	os.write_file(legacy, legacy_text.replace('C:${hyprland[0].archive_identity}\n',
		'C:Q1AAAAAAAAAAAAAAAAAAAAAAAAAAA=\n'))!
	reject(builder, proof, build, 'changed-legacy-identity', env, 1, 'change the prior package selection for hyprland', false)!
	os.write_file(legacy, legacy_text)!

	verified := 'verified ${packages.len} selected Alpine packages'
	cold := run_builder(builder, proof, 'cold-cache', env, 0, '', true)!
	if !cold.contains('fetching main_APKINDEX.tar.gz') || !cold.contains(verified)
		|| os.exists(build + '/staging/legacy-stage') {
		return error('cold cache did not authenticate and publish the Hyprland stage')
	}
	assert_selections(retained, build)!
	expected := output_key(build)!
	expected_cache := cachekey.content_key([downloads], false)!
	println('PASS cold cache authenticated and published all ${packages.len} original runtime and build APKs')

	index := downloads + '/community_APKINDEX.tar.gz'
	index_bytes := os.read_bytes(index)!
	mut damaged_index := index_bytes.clone()
	damaged_index[damaged_index.len - 24] ^= 1
	os.write_file_array(index, damaged_index)!
	reject(builder, proof, build, 'damaged-index', env, 1, 'RSA signature verification failed', false)!
	os.write_file_array(index, index_bytes)!
	// The cursor is special because it is pinned to Alpine's previous key.
	cursor_path := downloads + '/capitaine-cursors-4-r1.apk'
	cursor_bytes := os.read_bytes(cursor_path)!
	os.cp(downloads + '/hyprland-0.54.3-r0.apk', cursor_path)!
	reject(builder, proof, build, 'substituted-cursor-apk', env, 1,
		'capitaine-cursors-4-r1.apk: APK control digest differs', false)!
	os.write_file_array(cursor_path, cursor_bytes)!
	build_only := os.read_lines(retained + '/' + selections[1])!.filter(it.contains('\tlibgcc-static-'))
	if build_only.len != 1 { return error('expected a build-only libgcc-static APK') }
	name := build_only[0].all_after('\t')
	path := downloads + '/' + name
	original := os.read_bytes(path)!
	mut damaged_payload := original.clone()
	damaged_payload[damaged_payload.len - 9] ^= 1
	os.write_file_array(path, damaged_payload)!
	reject(builder, proof, build, 'damaged-build-apk', env, 1, '${name}: APK payload SHA-256 mismatch', false)!
	os.write_file_array(path, original)!
	println('PASS invalid indexes and both runtime and build APK changes were refused before extraction')

	$if macos {
		os.write_file(build + '/' + selections[1], 'prior build selection\n')!
		os.rm(path)!
		os.exec_opt(['chflags', 'uchg', build + '/staging'])!
		{
			defer { os.exec(['chflags', 'nouchg', build + '/staging']) }
			reject(builder, proof, build, 'blocked-publication', env, 1, 'staging', true)!
		}
		os.write_file(build + '/' + selections[1], os.read_file(retained + '/' + selections[1])!)!
		os.write_file_array(path, original)!
		println('PASS blocked publication restored the prior Hyprland stage and selections without adding cache files')
	}
	os.mv(mirror, proof + '/offline mirror')!
	warm := run_builder(builder, proof, 'offline-cache', env, 0, '', true)!
	if !warm.contains(verified) || warm.contains('  fetching ') || output_key(build)! != expected
		|| cachekey.content_key([downloads], false)! != expected_cache {
		return error('warm offline build did not reproduce the authenticated Hyprland stage')
	}
	println('PASS warmed signed cache reproduced the Hyprland stage offline')
}

fn main() {
	if os.args.len != 5 {
		eprintln('Usage: hyprland-signed-layer BUILDER HISTORICAL_BUILD AUTHENTICATED_BUILD NEW_STATE')
		exit(2)
	}
	qualify(os.abs_path(os.args[1]), os.abs_path(os.args[2]), os.abs_path(os.args[3]),
		os.abs_path(os.args[4])) or {
		eprintln(err)
		exit(1)
	}
}
