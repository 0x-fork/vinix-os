// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import cachekey
import json2
import net.urllib
import os
import sourcecommand

const repositories = ['main', 'community']
const selections = ['packages', 'image-packages', 'provenance-packages']

fn output_key(build string) !string {
	paths := [...selections, 'staging', 'image-root', 'busybox-rootfs.tar']
	return cachekey.content_key(paths.map(os.join_path(build, it)), false)
}

fn run_builder(builder string, proof string, name string, env map[string]string, status int,
	diagnostic string, extracted bool) !string {
	result := sourcecommand.capture([builder], env, 240, 128 * 1024, unsafe { nil })!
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
	run_builder(builder, proof, name, env, status, diagnostic, extracted)!
	if output_key(build)! != stage || cachekey.content_key([build + '/downloads'], false)! != cache
		|| os.ls(build)!.any(it.starts_with('.alpine-docker.')) {
		return error('${name}: refusal changed existing outputs, cache or scratch')
	}
}

fn package_row(line string) !(string, string) {
	repository, filename := line.split_once('\t') or { return error('invalid retained selection') }
	if repository !in repositories || filename != os.file_name(filename) || !filename.ends_with('.apk') {
		return error('invalid retained package path')
	}
	return repository, filename
}

fn activate_mirror(retained string, mirror string, selection []string) ! {
	for repository in repositories {
		path := '${mirror}/${repository}/aarch64'
		os.mkdir_all(path)!
		os.symlink('${retained}/downloads/${repository}_APKINDEX.tar.gz', path + '/APKINDEX.tar.gz')!
	}
	for row in selection {
		repository, filename := package_row(row)!
		os.symlink('${retained}/downloads/${filename}', '${mirror}/${repository}/aarch64/${filename}')!
	}
}

fn qualify(builder string, retained string, production string, proof string) ! {
	if output_key(retained)! != output_key(production)! {
		return error('authenticated production changed the historical Docker outputs')
	}
	println('PASS production retained the historical stage, offline BusyBox image and all selections')
	os.mkdir(proof)!
	build := proof + '/build with spaces'
	downloads := build + '/downloads'
	mirror := proof + '/signed mirror'
	os.mkdir_all(downloads)!
	os.mkdir(build + '/staging')!
	os.mkdir(build + '/image-root')!
	os.write_file(build + '/staging/legacy-stage', 'prior Docker stage\n')!
	os.write_file(build + '/image-root/legacy-image', 'prior offline image\n')!
	os.write_file(build + '/busybox-rootfs.tar', 'prior offline tar\n')!
	for selection in selections {
		os.write_file(build + '/' + selection, 'prior selection\n')!
	}
	for repository in repositories {
		name := '${repository}_APKINDEX'
		os.cp('${retained}/downloads/${name}', '${downloads}/${name}')!
	}
	mut env := os.environ()
	env['VINIX_DOCKER_BUILD_DIR'] = build
	env['ALPINE_MIRROR'] = 'file://${mirror.split('/').map(urllib.path_escape(it)).join('/')}'
	reject(builder, proof, build, 'unsigned-cache', env, 37, 'curl: (37)', false)!
	packages := os.read_file(retained + '/provenance-packages')!.split_into_lines()
	runtime := os.read_file(retained + '/packages')!.split_into_lines()
	smoke := os.read_file(retained + '/image-packages')!.split_into_lines()
	busybox_rows := smoke.filter(it.starts_with('main\tbusybox-static-'))
	if runtime.len == 0 || busybox_rows.len != 1 {
		return error('expected Docker runtime and offline BusyBox selections')
	}
	activate_mirror(retained, mirror, packages)!
	legacy := downloads + '/community_APKINDEX'
	legacy_bytes := os.read_bytes(legacy)!
	os.write_file(legacy, 'changed unpacked index\n')!
	reject(builder, proof, build, 'changed-legacy-index', env, 1, 'differs from the prior community selection', false)!
	os.write_file_array(legacy, legacy_bytes)!

	verified := 'verified ${packages.len} selected Alpine packages'
	cold := run_builder(builder, proof, 'cold-cache', env, 0, '', true)!
	if !cold.contains('fetching main_APKINDEX.tar.gz') || !cold.contains(verified)
		|| os.exists(build + '/staging/legacy-stage') || os.exists(build + '/image-root/legacy-image') {
		return error('cold cache did not authenticate and publish both Docker inputs')
	}
	for selection in selections {
		if os.read_file(build + '/' + selection)! != os.read_file(retained + '/' + selection)! {
			return error('cold cache changed ${selection}')
		}
	}
	expected := output_key(build)!
	expected_cache := cachekey.content_key([downloads], false)!
	println('PASS cold cache authenticated and published all ${packages.len} Docker and offline BusyBox APKs')

	index := downloads + '/community_APKINDEX.tar.gz'
	index_bytes := os.read_bytes(index)!
	mut damaged_index := index_bytes.clone()
	damaged_index[damaged_index.len - 24] ^= 1
	os.write_file_array(index, damaged_index)!
	reject(builder, proof, build, 'damaged-index', env, 1, 'RSA signature verification failed', false)!
	os.write_file_array(index, index_bytes)!
	_, runtime_apk := package_row(runtime[0])!
	_, busybox_apk := package_row(busybox_rows[0])!
	runtime_path := '${downloads}/${runtime_apk}'
	busybox_path := '${downloads}/${busybox_apk}'
	runtime_bytes := os.read_bytes(runtime_path)!
	os.cp(busybox_path, runtime_path)!
	reject(builder, proof, build, 'substituted-runtime-apk', env, 1, '${runtime_apk}: APK control digest differs', false)!
	os.write_file_array(runtime_path, runtime_bytes)!
	busybox_bytes := os.read_bytes(busybox_path)!
	mut damaged_payload := busybox_bytes.clone()
	damaged_payload[damaged_payload.len - 9] ^= 1
	os.write_file_array(busybox_path, damaged_payload)!
	reject(builder, proof, build, 'damaged-smoke-payload', env, 1, '${busybox_apk}: APK payload SHA-256 mismatch', false)!
	os.write_file_array(busybox_path, busybox_bytes)!
	println('PASS invalid indexes and both runtime and offline image APK changes were refused before extraction')

	$if macos {
		os.write_file(build + '/image-packages', 'previous image selection\n')!
		os.rm(busybox_path)!
		os.exec_opt(['chflags', 'uchg', build + '/staging'])!
		{
			defer { os.exec(['chflags', 'nouchg', build + '/staging']) }
			reject(builder, proof, build, 'blocked-publication', env, 1, 'staging', true)!
		}
		os.write_file(build + '/image-packages', os.read_file(retained + '/image-packages')!)!
		os.write_file_array(busybox_path, busybox_bytes)!
		println('PASS blocked publication restored both Docker payloads and their selections without adding cache files')
	}
	os.mv(mirror, proof + '/offline mirror')!
	warm := run_builder(builder, proof, 'offline-cache', env, 0, '', true)!
	if !warm.contains(verified) || warm.contains('  fetching ') || output_key(build)! != expected
		|| cachekey.content_key([downloads], false)! != expected_cache {
		return error('warm offline build did not reproduce both authenticated Docker outputs')
	}
	println('PASS warmed signed cache reproduced both Docker outputs offline')
}

fn main() {
	if os.args.len != 5 {
		eprintln('Usage: docker-signed-layer BUILDER HISTORICAL_BUILD AUTHENTICATED_BUILD NEW_STATE')
		exit(2)
	}
	qualify(os.abs_path(os.args[1]), os.abs_path(os.args[2]), os.abs_path(os.args[3]),
		os.abs_path(os.args[4])) or {
		eprintln(err)
		exit(1)
	}
}
