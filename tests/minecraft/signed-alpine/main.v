// SPDX-License-Identifier: GPL-2.0-or-later
module main

import json2
import net.urllib
import os
import sourcecommand

const receipt = '/alpine-staging/usr/share/vinix/provenance/alpine-minecraft.json'
const repositories = ['main', 'community']
const key_override = 'VINIX_MINECRAFT_ALPINE_INDEX_KEY'
const pin_override = 'VINIX_MINECRAFT_ALPINE_INDEX_KEY_SHA256'

fn builder_case(builder string, work string, name string, env map[string]string, status int, diagnostic string) ! {
	result := sourcecommand.capture([builder, '--alpine-only'], env, 180, 128 * 1024, unsafe { nil })!
	os.write_file(work + '/' + name + '.json', json2.encode(result))!
	if result.status != status || !result.stderr.contains(diagnostic) {
		return error('${name}: unexpected status ${result.status}: ${result.stderr}')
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
	builder_case(builder, work, 'valid', env, 0, '')!
	if os.read_file(build + '/packages')! != selection || os.exists(build + '/staging')
		|| os.exists(build + '/game-cache') || !os.is_file(build + '/alpine-staging/lib/libgcompat.so.0')
		|| !os.is_file(build + '/alpine-staging/usr/lib/gallium-pipe/pipe_swrast.so') {
		return error('signed support stage differs from the retained selection or lacks its runtime')
	}
	mut expected := json2.decode[json2.Any](os.read_file(retained + receipt)!)!.as_map()
	expected.delete('mirror') // This fixture transports the same APKs through a local file URL.
	generated := os.read_file(build + receipt)!
	if json2.decode[json2.Any](generated)! != json2.Any(expected) {
		return error('package provenance differs from the retained stage')
	}
	println('PASS signed main and community indexes staged the 55 retained APKs')

	mut custom := env.clone()
	custom[key_override] = os.dir(os.dir(builder)) + '/build-support/minecraft/alpine-keys/alpine-devel@lists.alpinelinux.org-616ae350.rsa.pub'
	builder_case(builder, work, 'missing-pin', custom, 2, 'Set both VINIX_MINECRAFT_ALPINE_INDEX_KEY')!
	custom[pin_override] = '0'.repeat(64)
	builder_case(builder, work, 'wrong-pin', custom, 1, 'Alpine public key SHA-256 pin mismatch')!
	mut changed := os.read_bytes(mirror + '/community/aarch64/APKINDEX.tar.gz')!
	if changed.len < 1024 { return error('retained community index is incomplete') }
	changed[changed.len - 24] ^= 1
	os.write_file_array(mirror + '/community/aarch64/APKINDEX.tar.gz', changed)!
	builder_case(builder, work, 'tampered-community', env, 1, 'Alpine index RSA signature verification failed')!
	if os.read_file(build + '/packages')! != selection || os.read_file(build + receipt)! != generated
		|| os.ls(build)!.any(it.starts_with('.alpine-resolution.')) {
		return error('signature failure changed the staged result or left a partial selection')
	}
	for repository in repositories {
		name := '${repository}_APKINDEX.tar.gz'
		if os.read_bytes(downloads + '/' + name)! != os.read_bytes(retained + '/downloads/' + name)! {
			return error('signature failure replaced a retained index')
		}
	}
	println('PASS missing pin, wrong pin, and tampered community index preserved the verified stage')
}

fn main() {
	qualify(os.args[1..]) or {
		eprintln(err)
		exit(1)
	}
}
