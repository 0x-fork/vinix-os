// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module alpinelayertest

import cachekey
import json2
import net.urllib
import os
import sourcecommand

const repositories = ['main', 'community']

fn run_builder(builder string, state string, name string, env map[string]string, code int,
	diagnostic string, extracted bool) !sourcecommand.Output {
	result := sourcecommand.capture([builder], env, 300, 128 * 1024, unsafe { nil })!
	os.write_file('${state}/${name}.json', json2.encode(result))!
	if result.status != code || !result.stderr.contains(diagnostic)
		|| result.stdout.contains('  extracting ') != extracted {
		return error('${name}: unexpected builder status ${result.status}: ${result.stderr}')
	}
	return result
}

fn stage_key(build string, layer string) !string {
	mut paths := [build + '/staging', build + '/packages']
	if layer == 'qemu-system' { paths << build + '/vinix-vnc-window.c' }
	return cachekey.content_key(paths, false)
}

fn check_stage(build string, expected string, layer string) ! {
	if stage_key(build, layer)! != expected || os.ls(build)!.any(it.starts_with('.alpine-${layer}.')) {
		return error('the published ${layer} stage or package list changed, or private scratch remains')
	}
}

fn qualify(layer string, builder string, retained string, baseline string, state string) ! {
	os.mkdir(state)!
	build := state + '/build with spaces'
	downloads := build + '/downloads'
	mirror := state + '/mirror with spaces'
	os.mkdir_all(downloads)!
	for repository in repositories {
		destination := '${mirror}/${repository}/aarch64'
		os.mkdir_all(destination)!
		os.cp('${retained}/downloads/${repository}_APKINDEX.tar.gz', destination + '/APKINDEX.tar.gz')!
		os.write_file('${downloads}/${repository}_APKINDEX', 'intentionally invalid legacy index')!
	}
	selection := os.read_file(retained + '/packages')!
	packages := selection.split_into_lines()
	if packages.len < 2 { return error('expected at least two retained APKs') }
	for line in packages {
		repository, name := line.split_once('\t') or { return error('invalid package list') }
		if repository !in repositories || name != os.file_name(name) || !name.ends_with('.apk') {
			return error('invalid package path')
		}
		os.cp('${retained}/downloads/${name}', '${mirror}/${repository}/aarch64/${name}')!
	}
	mut env := os.environ()
	env['VINIX_${layer.to_upper().replace('-', '_')}_BUILD_DIR'] = build
	env['ALPINE_MIRROR'] = 'file://${mirror.split('/').map(urllib.path_escape(it)).join('/')}'
	cold := run_builder(builder, state, 'cold-cache', env, 0, '', true)!
	expected := stage_key(baseline, layer)!
	if !cold.stdout.contains('verified ${packages.len} selected Alpine packages')
		|| os.read_file(build + '/packages')! != selection {
		return error('the authenticated build selected different APKs')
	}
	check_stage(build, expected, layer)!
	println('PASS all ${packages.len} authenticated APKs reproduced the legacy stage and package list')

	index := downloads + '/community_APKINDEX.tar.gz'
	original_index := os.read_bytes(index)!
	mut damaged_index := original_index.clone()
	damaged_index[damaged_index.len - 24] ^= 1
	os.write_file_array(index, damaged_index)!
	run_builder(builder, state, 'damaged-index', env, 1, 'Alpine index RSA signature verification failed', false)!
	check_stage(build, expected, layer)!
	if os.read_bytes(index)! != damaged_index { return error('the cache silently repaired a rejected signed index') }
	os.write_file_array(index, original_index)!

	_, first := packages[0].split_once('\t') or { return error('invalid first APK') }
	_, last := packages.last().split_once('\t') or { return error('invalid last APK') }
	last_path := '${downloads}/${last}'
	original_apk := os.read_bytes(last_path)!
	os.cp('${downloads}/${first}', last_path)!
	run_builder(builder, state, 'substituted-final-apk', env, 1, '${last}: APK control digest differs', false)!
	check_stage(build, expected, layer)!
	mut damaged_apk := original_apk.clone()
	damaged_apk[damaged_apk.len - 9] ^= 1
	os.write_file_array(last_path, damaged_apk)!
	run_builder(builder, state, 'damaged-final-apk', env, 1, '${last}: APK payload SHA-256 mismatch', false)!
	check_stage(build, expected, layer)!
	if os.read_bytes(last_path)! != damaged_apk { return error('the cache silently repaired a rejected APK') }
	os.write_file_array(last_path, original_apk)!
	println('PASS damaged signed index, substituted last APK and altered last payload refused before extraction')

	$if macos {
		os.write_file(build + '/packages', 'previous selection\n')!
		if layer == 'qemu-system' {
			os.write_file(build + '/vinix-vnc-window.c', 'previous VNC source\n')!
		}
		prior := stage_key(build, layer)!
		if os.exec(['chflags', 'uchg', build + '/staging']).exit_code != 0 {
			return error('could not protect the published stage')
		}
		defer { os.exec(['chflags', 'nouchg', build + '/staging']) }
		run_builder(builder, state, 'publish-refusal', env, 1, 'could not exchange ${build}/staging', true)!
		check_stage(build, prior, layer)!
		println('PASS immutable stage refused publication and restored the previous package list')
	}

	os.rename(mirror, mirror + '.offline')!
	defer { os.rename(mirror + '.offline', mirror) or {} }
	warm := run_builder(builder, state, 'warm-cache', env, 0, '', true)!
	if warm.stdout.contains('fetching') || warm.stdout.contains('downloading')
		|| !warm.stdout.contains('verified ${packages.len} selected Alpine packages') {
		return error('offline rebuild did not verify the cached inputs')
	}
	check_stage(build, expected, layer)!
	println('PASS complete signed cache rebuilt with the mirror unavailable')
}

pub fn run(layer string, args []string) int {
	if args.len != 4 {
		eprintln('Usage: ${layer}-signed-layer BUILDER RETAINED_INPUTS BASELINE_BUILD NEW_STATE')
		return 2
	}
	qualify(layer, os.abs_path(args[0]), os.abs_path(args[1]), os.abs_path(args[2]),
		os.abs_path(args[3])) or {
		eprintln(err)
		return 1
	}
	return 0
}
