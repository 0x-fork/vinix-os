// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import cachekey
import crypto.sha256
import json2
import net.urllib
import os
import sourcecommand

const repositories = ['main', 'community']

struct SmokeInput {
	path   string
	sha256 string
}

struct SmokeReceipt {
	arch              string
	executable_sha256 string
	compiler_sha256   string
	runtime_sha256    string
	inputs            []SmokeInput
}

fn run_builder(builder string, proof string, name string, env map[string]string, diagnostic string,
	extract bool) !string {
	result := sourcecommand.capture([builder], env, 240, 128 * 1024, unsafe { nil })!
	os.write_file('${proof}/${name}.json', json2.encode(result))!
	if (result.status == 0) != (diagnostic == '') || !result.stderr.contains(diagnostic)
		|| result.stdout.contains('  extracting ') != extract {
		return error('${name}: unexpected builder status ${result.status}: ${result.stderr}')
	}
	return result.stdout
}

fn output_key(build string) !string {
	return cachekey.content_key([build + '/staging', build + '/packages'], false)
}

fn replay_key(build string) !string {
	stage := build + '/staging'
	smoke := stage + '/root/python3-smoke'
	receipt := json2.decode[SmokeReceipt](os.read_file(smoke + '.native.json')!)!
	if receipt.arch != 'aarch64' || receipt.executable_sha256 != sha256.sum(os.read_bytes(smoke)!).hex()
		|| receipt.compiler_sha256.len != 64 || receipt.runtime_sha256.len != 64
		|| receipt.inputs.len == 0 || receipt.inputs.any(it.path == '' || it.sha256.len != 64) {
		return error('native smoke receipt does not identify the staged build')
	}
	// The native smoke receipt records its randomized compiler work path.
	// Compare its input and output identities separately from the staged tree.
	mut paths := ['packages']
	paths << os.ls(stage)!.sorted().filter(it != 'root').map('staging/' + it)
	paths << os.ls(stage + '/root')!.sorted().filter(it != 'python3-smoke.native.json').map('staging/root/' + it)
	contents := cachekey.content_key(paths.map(os.join_path(build, it)), false)!
	modes := [os.lstat(stage)!.mode, os.lstat(stage + '/root')!.mode]
	return json2.encode(receipt) + '\n' + modes.str() + '\n' + paths.join('\n') + '\n' + contents
}

fn reject(builder string, proof string, build string, name string, env map[string]string,
	diagnostic string, extract bool) ! {
	stage := output_key(build)!
	cache := cachekey.content_key([build + '/downloads'], false)!
	run_builder(builder, proof, name, env, diagnostic, extract)!
	if output_key(build)! != stage || cachekey.content_key([build + '/downloads'], false)! != cache
		|| os.ls(build)!.any(it.starts_with('.alpine-developer-tools.')) {
		return error('${name}: refusal changed existing outputs, cache or scratch')
	}
}

fn activate_mirror(retained string, downloads string, mirror string, selection string) ![]string {
	for repository in repositories {
		path := '${mirror}/${repository}/aarch64'
		os.mkdir_all(path)!
		os.symlink('${retained}/downloads/${repository}_APKINDEX.tar.gz', path + '/APKINDEX.tar.gz')!
	}
	mut packages := []string{}
	for line in selection.split_into_lines() {
		repository, filename := line.split_once('\t') or { return error('invalid retained selection') }
		if repository !in repositories || filename != os.file_name(filename) || !filename.ends_with('.apk') {
			return error('invalid retained package path')
		}
		os.symlink('${retained}/downloads/${filename}', '${mirror}/${repository}/aarch64/${filename}')!
		packages << '${downloads}/${filename}'
	}
	if packages.len < 2 { return error('expected more than one selected APK') }
	return packages
}

fn qualify(builder string, retained string, proof string) ! {
	os.mkdir(proof)!
	build := proof + '/build with spaces'
	downloads := build + '/downloads'
	mirror := proof + '/signed mirror'
	os.mkdir_all(downloads)!
	os.mkdir(build + '/staging')!
	os.write_file(build + '/staging/legacy-stage', 'prior stage\n')!
	os.write_file(build + '/packages', 'prior selection\n')!
	selection := os.read_file(retained + '/packages')!
	for repository in repositories {
		name := '${repository}_APKINDEX'
		os.cp('${retained}/downloads/${name}', '${downloads}/${name}')!
	}
	mut env := os.environ()
	env['VINIX_DEVELOPER_TOOLS_BUILD_DIR'] = build
	env['ALPINE_MIRROR'] = 'file://${mirror.split('/').map(urllib.path_escape(it)).join('/')}'
	reject(builder, proof, build, 'unsigned-cache', env, 'curl: (37)', false)!
	packages := activate_mirror(retained, downloads, mirror, selection)!
	legacy := downloads + '/community_APKINDEX'
	legacy_bytes := os.read_bytes(legacy)!
	os.write_file(legacy, 'changed unpacked index\n')!
	reject(builder, proof, build, 'changed-legacy-index', env, 'differs from the prior community selection', false)!
	os.write_file_array(legacy, legacy_bytes)!
	verified := 'verified ${packages.len} selected Alpine packages'
	cold := run_builder(builder, proof, 'cold-cache', env, '', true)!
	if !cold.contains('fetching main_APKINDEX.tar.gz') || !cold.contains(verified)
		|| os.read_file(build + '/packages')! != selection || os.exists(build + '/staging/legacy-stage') {
		return error('cold cache did not authenticate and reproduce the selected developer tools')
	}
	expected := replay_key(build)!
	println('PASS cold cache authenticated and published all ${packages.len} historical developer-tools APKs')
	os.mv(mirror, proof + '/offline mirror')!

	index := downloads + '/community_APKINDEX.tar.gz'
	index_bytes := os.read_bytes(index)!
	mut modified_index := index_bytes.clone()
	modified_index[modified_index.len - 24] ^= 1
	os.write_file_array(index, modified_index)!
	reject(builder, proof, build, 'damaged-index', env, 'RSA signature verification failed', false)!
	os.write_file_array(index, index_bytes)!
	last := packages.last()
	last_bytes := os.read_bytes(last)!
	os.cp(packages[0], last)!
	reject(builder, proof, build, 'substituted-apk', env, 'APK control digest differs', false)!
	mut damaged_payload := last_bytes.clone()
	damaged_payload[damaged_payload.len - 9] ^= 1
	os.write_file_array(last, damaged_payload)!
	reject(builder, proof, build, 'damaged-payload', env, 'APK payload SHA-256 mismatch', false)!
	os.write_file_array(last, last_bytes)!
	println('PASS unsigned, changed, substituted and damaged inputs left the previous stage and cache intact')

	$if macos {
		os.write_file(build + '/packages', 'previous selection\n')!
		os.exec_opt(['chflags', 'uchg', build + '/staging'])!
		{
			defer { os.exec(['chflags', 'nouchg', build + '/staging']) }
			reject(builder, proof, build, 'blocked-exchange', env, 'staging', true)!
		}
		os.write_file(build + '/packages', selection)!
		println('PASS a blocked publication retained the previous stage and restored its selection')
	}
	warm := run_builder(builder, proof, 'offline-cache', env, '', true)!
	if !warm.contains(verified) || warm.contains('  fetching ') || replay_key(build)! != expected {
		return error('warm offline build did not reproduce the authenticated stage')
	}
	println('PASS warmed signed cache reproduced the complete stage offline')
}

fn main() {
	if os.args.len != 4 {
		eprintln('Usage: developer-tools-signed-layer BUILDER RETAINED_BUILD NEW_STATE')
		exit(2)
	}
	qualify(os.abs_path(os.args[1]), os.abs_path(os.args[2]), os.abs_path(os.args[3])) or {
		eprintln(err)
		exit(1)
	}
}
