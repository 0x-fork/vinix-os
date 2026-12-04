// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import cachekey
import json2
import net.urllib
import os
import sourcecommand

const repositories = ['main', 'community']

fn build_case(builder string, state string, name string, env map[string]string, status int,
	diagnostic string, extracted bool) !sourcecommand.Output {
	result := sourcecommand.capture([builder], env, 300, 256 * 1024, unsafe { nil })!
	os.write_file('${state}/${name}.json', json2.encode(result))!
	if result.status != status || !result.stderr.contains(diagnostic)
		|| result.stdout.contains('  extracting ') != extracted {
		return error('${name}: unexpected builder status ${result.status}: ${result.stderr}')
	}
	return result
}

fn published_key(build string) !string {
	return cachekey.content_key([build + '/staging', build + '/packages',
		build + '/gtk-smoke-auto-close.o'], false)
}

fn assert_preserved(build string, expected string) ! {
	if published_key(build)! != expected || os.ls(build)!.any(it.starts_with('.alpine-network.')) {
		return error('refusal changed the published stage, package list or helper, or left private scratch')
	}
}

fn qualify(args []string) ! {
	if args.len != 5 || args[1] !in ['aarch64', 'x86_64'] {
		return error('usage: signed-layer BUILDER aarch64|x86_64 RETAINED_INPUTS BASELINE_BUILD NEW_STATE')
	}
	builder := os.abs_path(args[0])
	arch := args[1]
	retained := os.abs_path(args[2])
	baseline := os.abs_path(args[3])
	state := os.abs_path(args[4])
	os.mkdir(state)!
	build := state + '/build with spaces'
	downloads := build + '/downloads'
	mirror := state + '/mirror with spaces'
	os.mkdir_all(downloads)!
	for repository in repositories {
		destination := '${mirror}/${repository}/${arch}'
		os.mkdir_all(destination)!
		os.cp('${retained}/downloads/${repository}_APKINDEX.tar.gz', destination + '/APKINDEX.tar.gz')!
		// A legacy unpacked index is deliberately available throughout the replay.
		os.cp('${retained}/downloads/${repository}_APKINDEX', '${downloads}/${repository}_APKINDEX')!
	}
	selection := os.read_file(retained + '/packages')!
	packages := selection.split_into_lines()
	if packages.len < 2 {
		return error('the retained package selection must contain at least two archives')
	}
	for line in packages {
		repository, filename := line.split_once('\t') or { return error('invalid retained package line') }
		if repository !in repositories || filename != os.file_name(filename) || !filename.ends_with('.apk') {
			return error('invalid retained package path')
		}
		os.cp('${retained}/downloads/${filename}', '${mirror}/${repository}/${arch}/${filename}')!
	}
	mut env := os.environ()
	env['VINIX_ARCH'] = arch
	env['VINIX_NETWORK_TOOLS_BUILD_DIR'] = build
	env['ALPINE_MIRROR'] = 'file://${mirror.split('/').map(urllib.path_escape(it)).join('/')}'
	valid := build_case(builder, state, 'cold-cache', env, 0, '', true)!
	expected := published_key(build)!
	if !valid.stdout.contains('verified ${packages.len} selected Alpine packages')
		|| os.read_file(build + '/packages')! != selection || published_key(baseline)! != expected {
		return error('authenticated build differs from the legacy outputs for ${arch}')
	}
	println('PASS ${arch} ${packages.len} authenticated APKs matched every legacy staged path, mode, link and byte')

	sentinel := build + '/staging/.signature-qualification-sentinel'
	os.write_file(sentinel, 'previous complete stage')!
	protected := published_key(build)!
	index := downloads + '/community_APKINDEX.tar.gz'
	original_index := os.read_bytes(index)!
	mut changed_index := original_index.clone()
	changed_index[changed_index.len - 24] ^= 1
	os.write_file_array(index, changed_index)!
	build_case(builder, state, 'tampered-community', env, 1, 'Alpine index RSA signature verification failed', false)!
	assert_preserved(build, protected)!
	if os.read_bytes(index)! != changed_index {
		return error('refused community index was replaced')
	}
	os.write_file_array(index, original_index)!

	_, first := packages[0].split_once('\t') or { return error('invalid first package') }
	_, last := packages.last().split_once('\t') or { return error('invalid last package') }
	cached_apk := '${downloads}/${last}'
	original_apk := os.read_bytes(cached_apk)!
	// The mirror still has the genuine APK. A corrupted cache must fail closed.
	os.cp('${downloads}/${first}', cached_apk)!
	build_case(builder, state, 'substituted-apk', env, 1, '${last}: APK control digest differs', false)!
	assert_preserved(build, protected)!
	mut changed_apk := original_apk.clone()
	changed_apk[changed_apk.len - 9] ^= 1
	os.write_file_array(cached_apk, changed_apk)!
	build_case(builder, state, 'tampered-payload', env, 1, '${last}: APK payload SHA-256 mismatch', false)!
	assert_preserved(build, protected)!
	if os.read_bytes(cached_apk)! != changed_apk {
		return error('refused package was replaced')
	}
	os.write_file_array(cached_apk, original_apk)!
	println('PASS ${arch} damaged community index and substituted or altered final APK preserved the published tree')

	$if macos {
		refuse_stage_exchange(builder, build, state, env)!
		println('PASS ${arch} failed stage exchange restored the prior stage and both publication files')
	}

	saved_mirror := mirror + '.offline'
	os.rename(mirror, saved_mirror)!
	defer { os.rename(saved_mirror, mirror) or {} }
	first_publish := spawn build_case(builder, state, 'warm-cache-first', env, 0, '', true)
	second_publish := spawn build_case(builder, state, 'warm-cache-second', env, 0, '', true)
	for warm in [first_publish.wait()!, second_publish.wait()!] {
		if warm.stdout.contains('fetching') || warm.stdout.contains('downloading')
			|| !warm.stdout.contains('verified ${packages.len} selected Alpine packages') {
			return error('warm replay did not use the signed cache')
		}
	}
	assert_preserved(build, expected)!
	println('PASS ${arch} competing builds reverified and published from the complete cache with the mirror offline')
}

fn refuse_stage_exchange(builder string, build string, state string, env map[string]string) ! {
	stage := build + '/staging'
	// Give both publication files distinct prior contents so a partial write
	// would change the key even when all inputs resolve to the same stage.
	os.write_file(build + '/packages', 'previous package selection\n')!
	os.write_file(build + '/gtk-smoke-auto-close.o', 'previous GTK helper')!
	prior := published_key(build)!
	command(['chflags', 'uchg', stage])!
	defer { command(['chflags', 'nouchg', stage]) or {} }
	build_case(builder, state, 'refused-stage-exchange', env, 1, 'could not exchange ${stage}', true)!
	assert_preserved(build, prior)!
}

fn run(args []string) ! {
	if args.len > 0 && args[0] == '--iso' {
		qualify_iso(args[1..])!
		return
	}
	qualify(args)!
}

fn main() {
	run(os.args[1..]) or {
		eprintln(err)
		exit(1)
	}
}
