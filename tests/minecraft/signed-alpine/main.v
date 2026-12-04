// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import json2
import net.urllib
import os
import sourcecommand

const receipt = '/alpine-staging/usr/share/vinix/provenance/alpine-minecraft.json'
const repositories = ['main', 'community']
const key_override = 'VINIX_MINECRAFT_ALPINE_INDEX_KEY'
const pin_override = 'VINIX_MINECRAFT_ALPINE_INDEX_KEY_SHA256'

fn builder_case(builder string, work string, name string, env map[string]string, status int, diagnostic string) !sourcecommand.Output {
	result := sourcecommand.capture([builder, '--alpine-only'], env, 180, 128 * 1024, unsafe { nil })!
	os.write_file(work + '/' + name + '.json', json2.encode(result))!
	if result.status != status || !result.stderr.contains(diagnostic) {
		return error('${name}: unexpected status ${result.status}: ${result.stderr}')
	}
	return result
}

fn check_preserved(build string, downloads string, retained string, selection string, generated string,
	sentinel string) ! {
	if os.read_file(build + '/packages')! != selection || os.read_file(build + receipt)! != generated
		|| os.read_file(sentinel)! != 'previous verified stage'
		|| os.ls(build)!.any(it.starts_with('.alpine-resolution.')) {
		return error('authentication failure changed the staged result or left partial inputs')
	}
	for repository in repositories {
		name := '${repository}_APKINDEX.tar.gz'
		if os.read_bytes(downloads + '/' + name)! != os.read_bytes(retained + '/downloads/' + name)! {
			return error('authentication failure replaced a retained index')
		}
	}
}

fn qualify(args []string) ! {
	if args.len != 3 {
		return error('usage: signed-alpine MINECRAFT_BUILDER RETAINED_STAGE NEW_STATE')
	}
	builder := os.abs_path(args[0])
	retained := os.abs_path(args[1])
	work := os.abs_path(args[2])
	os.mkdir(work)!
	build := work + '/build with spaces'
	downloads := build + '/downloads'
	mirror := work + '/Alpine mirror'
	os.mkdir_all(downloads)!
	for repository in repositories {
		os.mkdir_all('${mirror}/${repository}/aarch64')!
		os.cp('${retained}/downloads/${repository}_APKINDEX.tar.gz',
			'${mirror}/${repository}/aarch64/APKINDEX.tar.gz')!
		// Keep the legacy unpacked inputs around to detect any fallback.
		os.cp('${retained}/downloads/${repository}_APKINDEX', '${downloads}/${repository}_APKINDEX')!
	}
	selection := os.read_file(retained + '/packages')!
	package_lines := selection.split_into_lines()
	if package_lines.len != 55 {
		return error('expected the retained 55-package Minecraft selection')
	}
	for line in package_lines {
		_, filename := line.split_once('\t') or { return error('invalid retained selection') }
		if filename != os.file_name(filename) || !filename.ends_with('.apk') {
			return error('invalid retained APK filename')
		}
		os.cp('${retained}/downloads/${filename}', '${downloads}/${filename}')!
	}
	mut env := os.environ()
	env['VINIX_MINECRAFT_BUILD_DIR'] = build
	env['ALPINE_MIRROR'] = 'file://${mirror.split('/').map(urllib.path_escape(it)).join('/')}'
	env.delete(key_override)
	env.delete(pin_override)
	valid := builder_case(builder, work, 'valid', env, 0, '')!
	if os.read_file(build + '/packages')! != selection || os.exists(build + '/staging')
		|| os.exists(build + '/game-cache') || !os.is_file(build + '/alpine-staging/lib/libgcompat.so.0')
		|| !os.is_file(build + '/alpine-staging/usr/lib/gallium-pipe/pipe_swrast.so')
		|| !valid.stdout.contains('verified 55 selected Alpine packages') {
		return error('signed support stage differs from the retained selection or lacks its runtime')
	}
	mut expected := json2.decode[json2.Any](os.read_file(retained + receipt)!)!.as_map()
	expected.delete('mirror') // This fixture transports the same APKs through a local file URL.
	generated := os.read_file(build + receipt)!
	if json2.decode[json2.Any](generated)! != json2.Any(expected) {
		return error('package provenance differs from the retained stage')
	}
	println('PASS signed main and community indexes authenticated the 55 retained APKs before staging')

	sentinel := build + '/alpine-staging/.qualification-sentinel'
	os.write_file(sentinel, 'previous verified stage')!
	mut custom := env.clone()
	custom[key_override] = os.dir(os.dir(builder)) + '/build-support/alpine-keys/alpine-devel@lists.alpinelinux.org-616ae350.rsa.pub'
	builder_case(builder, work, 'missing-pin', custom, 2, 'Set both VINIX_MINECRAFT_ALPINE_INDEX_KEY')!
	custom[pin_override] = '0'.repeat(64)
	builder_case(builder, work, 'wrong-pin', custom, 1, 'Alpine public key SHA-256 pin mismatch')!
	community := mirror + '/community/aarch64/APKINDEX.tar.gz'
	mut changed := os.read_bytes(community)!
	if changed.len < 1024 { return error('retained community index is incomplete') }
	changed[changed.len - 24] ^= 1
	os.write_file_array(community, changed)!
	builder_case(builder, work, 'tampered-community', env, 1, 'Alpine index RSA signature verification failed')!
	check_preserved(build, downloads, retained, selection, generated, sentinel)!
	println('PASS missing pin, wrong pin, and tampered community index preserved the verified stage')
	os.cp(retained + '/downloads/community_APKINDEX.tar.gz', community)!

	// Corrupt the final selected APK so every earlier archive can verify first.
	// Keep the genuine file on the mirror to detect a fallback after refusal.
	repository, filename := package_lines.last().split_once('\t') or { return error('invalid saved selection') }
	_, substituted := package_lines[0].split_once('\t') or { return error('invalid saved selection') }
	retained_apk := '${retained}/downloads/${filename}'
	cached_apk := '${downloads}/${filename}'
	os.cp(retained_apk, '${mirror}/${repository}/aarch64/${filename}')!
	os.cp('${retained}/downloads/${substituted}', cached_apk)!
	builder_case(builder, work, 'swapped-apk', env, 1, 'APK control digest differs from the signed repository index')!
	check_preserved(build, downloads, retained, selection, generated, sentinel)!

	mut corrupt := os.read_bytes(retained_apk)!
	corrupt[corrupt.len - 9] ^= 1
	os.write_file_array(cached_apk, corrupt)!
	builder_case(builder, work, 'tampered-apk-payload', env, 1, 'APK payload SHA-256 mismatch')!
	check_preserved(build, downloads, retained, selection, generated, sentinel)!
	os.cp(retained_apk, cached_apk)!
	os.rm(sentinel)!
	println('PASS substituted and tampered final APKs preserved the complete verified stage')
}

fn main() {
	qualify(os.args[1..]) or {
		eprintln(err)
		exit(1)
	}
}
