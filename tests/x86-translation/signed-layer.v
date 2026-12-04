// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import cachekey
import json2
import net.urllib
import os
import sourcecommand

const selections = ['native-packages', 'translator-packages', 'guest-packages']

fn invoke(builder string, state string, name string, env map[string]string, succeed bool,
	diagnostic string, extracted bool) !sourcecommand.Output {
	output := sourcecommand.capture([builder, '--translator-only'], env, 300, 256 * 1024, unsafe { nil })!
	os.write_file('${state}/${name}.json', json2.encode(output))!
	if (output.status == 0) != succeed || !output.stderr.contains(diagnostic)
		|| output.stdout.contains('  extracting ') != extracted {
		return error('${name}: unexpected exit ${output.status}: ${output.stderr}')
	}
	return output
}

fn stage_key(build string) !string {
	paths := ['staging', 'x86-translation-smoke.o', 'guest32-packages', 'office-generated', ...selections]
	return cachekey.content_key(paths.map(os.join_path(build, it)), false)
}

fn check_stage(build string, expected string) ! {
	if stage_key(build)! != expected || os.ls(build)!.any(it.starts_with('.alpine-qemu-user.')) {
		return error('the published translator stage or its companions changed, or scratch remains')
	}
}

fn write_previous_wine32(build string) ! {
	os.write_file('${build}/guest32-packages', 'prior wine32 selection\n')!
	os.mkdir('${build}/office-generated')!
	os.write_file('${build}/office-generated/fixture.c', 'prior generated file\n')!
}

fn verify_historical_replay(legacy string, signed string) ! {
	if stage_key(legacy)! != stage_key(signed)! {
		return error('verified translator output differs from the historical build')
	}
	println('PASS verified historical APKs reproduced both translator binaries, launchers, receipt and stage')
}

fn local_mirror(signed string, mirror string) ! {
	for arch, selection in {'aarch64': 'native-packages', 'x86_64': 'guest-packages'} {
		for repository in ['main', 'community'] {
			path := '${mirror}/${repository}/${arch}'
			os.mkdir_all(path)!
			os.cp('${signed}/downloads/${arch}_${repository}_APKINDEX.tar.gz', '${path}/APKINDEX.tar.gz')!
		}
		for row in os.read_lines('${signed}/${selection}')! {
			repository, name := row.split_once('\t') or { return error('invalid package selection') }
			if repository !in ['main', 'community'] || name != os.file_name(name) || !name.ends_with('.apk') {
				return error('invalid package path')
			}
			os.cp('${signed}/downloads/${arch}_${name}', '${mirror}/${repository}/${arch}/${name}')!
		}
	}
}

fn qualify(builder string, legacy string, signed string, state string) ! {
	verify_historical_replay(legacy, signed)!
	os.mkdir(state)!
	build := '${state}/build with spaces'
	cache := '${build}/downloads'
	mirror := '${state}/mirror with spaces'
	os.mkdir_all(cache)!
	os.mkdir('${build}/staging')!
	os.write_file('${build}/staging/old', 'unsigned stage')!
	for name in selections {
		os.write_file('${build}/${name}', 'old package list\n')!
	}
	write_previous_wine32(build)!
	os.write_file('${cache}/aarch64_main_APKINDEX', 'unsigned cache')!
	mut env := os.environ()
	for name in ['VINIX_OFFICE2010_MEDIA', 'VINIX_OFFICE2010_PREFIX', 'VINIX_WORD2013_MEDIA', 'VINIX_WORD2013_PREFIX'] {
		env.delete(name)
	}
	env['VINIX_X86_64_BUILD_DIR'] = build
	env['ALPINE_MIRROR'] = 'file://${mirror.split('/').map(urllib.path_escape(it)).join('/')}'
	before := stage_key(build)!
	legacy_cache := cachekey.content_key([cache], false)!
	invoke(builder, state, 'legacy-cache-offline', env, false, 'curl: (37)', false)!
	check_stage(build, before)!
	if cachekey.content_key([cache], false)! != legacy_cache { return error('unsigned-cache refusal modified the download cache') }

	local_mirror(signed, mirror)!
	cold := invoke(builder, state, 'cold-cache', env, true, '', true)!
	if !cold.stdout.contains('verified 33 selected Alpine packages for aarch64')
		|| !cold.stdout.contains('verified 2 selected Alpine packages for x86_64')
		|| os.exists('${build}/staging/old') || os.exists('${build}/guest32-packages')
		|| os.exists('${build}/office-generated') {
		return error('cold build did not authenticate and replace the unsigned stage')
	}
	for name in selections {
		if os.read_file('${build}/${name}')! != os.read_file('${legacy}/${name}')! {
			return error('changed package selection at ${name}')
		}
	}
	expected := stage_key(build)!
	initial_cache := cachekey.content_key([cache], false)!
	println('PASS signed cold build replaced the previous stage and retained its verified package inputs')

	index := '${cache}/aarch64_community_APKINDEX.tar.gz'
	index_bytes := os.read_bytes(index)!
	mut damaged_index := index_bytes.clone()
	damaged_index[damaged_index.len - 24] ^= 1
	os.write_file_array(index, damaged_index)!
	invoke(builder, state, 'damaged-index', env, false, 'Alpine index RSA signature verification failed', false)!
	check_stage(build, expected)!
	if os.read_bytes(index)! != damaged_index { return error('damaged cached index was replaced') }
	os.write_file_array(index, index_bytes)!

	guest := os.read_lines('${signed}/guest-packages')!
	_, first := guest[0].split_once('\t') or { return error('invalid first guest APK') }
	_, last := guest.last().split_once('\t') or { return error('invalid final guest APK') }
	apk := '${cache}/x86_64_${last}'
	apk_bytes := os.read_bytes(apk)!
	os.cp('${cache}/x86_64_${first}', apk)!
	invoke(builder, state, 'substituted-final-apk', env, false, '${last}: APK control digest differs', false)!
	check_stage(build, expected)!
	mut damaged_apk := apk_bytes.clone()
	damaged_apk[damaged_apk.len - 9] ^= 1
	os.write_file_array(apk, damaged_apk)!
	invoke(builder, state, 'damaged-final-apk', env, false, '${last}: APK payload SHA-256 mismatch', false)!
	check_stage(build, expected)!
	if os.read_bytes(apk)! != damaged_apk { return error('damaged cached APK was replaced') }
	os.write_file_array(apk, apk_bytes)!
	println('PASS damaged signed index and altered x86-64 APKs refused before native or guest extraction')

	$if macos {
		os.write_file('${build}/guest-packages', 'prior guest package selection\n')!
		write_previous_wine32(build)!
		prior := stage_key(build)!
		os.rm(index)!
		os.rm(apk)!
		prior_cache := cachekey.content_key([cache], false)!
		staging := '${build}/staging'
		if os.exec(['chflags', 'uchg', staging]).exit_code != 0 { return error('could not protect the published stage') }
		defer { os.exec(['chflags', 'nouchg', staging]) }
		invoke(builder, state, 'publish-refusal', env, false, 'could not exchange ${staging}', true)!
		check_stage(build, prior)!
		if cachekey.content_key([cache], false)! != prior_cache { return error('publication refusal changed the download cache') }
		os.write_file_array(index, index_bytes)!
		os.write_file_array(apk, apk_bytes)!
		println('PASS final stage exchange refusal restored the previous stage, companions and cache')
	}

	os.rename(mirror, mirror + '.offline')!
	first_publish := spawn invoke(builder, state, 'warm-cache-first', env, true, '', true)
	second_publish := spawn invoke(builder, state, 'warm-cache-second', env, true, '', true)
	for warm in [first_publish.wait()!, second_publish.wait()!] {
		if warm.stdout.contains('  downloading ') || !warm.stdout.contains('verified 33 selected Alpine packages for aarch64')
			|| !warm.stdout.contains('verified 2 selected Alpine packages for x86_64') {
			return error('offline rebuild omitted signature verification or attempted a download')
		}
	}
	check_stage(build, expected)!
	if cachekey.content_key([cache], false)! != initial_cache { return error('offline rebuild changed the download cache') }
	println('PASS competing builds authenticated and published from the warm cache with the mirror unavailable')
}

fn main() {
	if os.args.len != 5 {
		eprintln('Usage: qemu-user-signed-layer BUILDER LEGACY_BUILD AUTHENTICATED_BUILD NEW_STATE')
		exit(2)
	}
	qualify(os.real_path(os.args[1]), os.real_path(os.args[2]), os.real_path(os.args[3]),
		os.abs_path(os.args[4])) or {
		eprintln(err)
		exit(1)
	}
}
