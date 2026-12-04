// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import net.urllib
import os
import sourcecommand

const index_cache_name = 'tcc-community-APKINDEX.tar.gz'

fn run_prepare(helper string, arch string, repository string, cache string,
	work string) !sourcecommand.Output {
	os.mkdir(work)!
	return sourcecommand.capture([helper, arch, repository, cache, work], os.environ(), 60,
		128 * 1024, unsafe { nil })
}

fn verified(result sourcecommand.Output) ! {
	if result.status != 0 || !result.stdout.contains('verified 4 pinned Alpine TinyCC packages') {
		return error('could not authenticate the original TinyCC set: ${result.stderr}')
	}
}

fn refused(result sourcecommand.Output, work string, reason string) ! {
	if result.status != 1 || !result.stderr.contains(reason) || os.exists('${work}/payloads')
		|| os.exists('${work}/alpine-tcc.json') {
		return error('invalid TinyCC input reached verified output: ${result.stdout} ${result.stderr}')
	}
}

fn damage(path string) ![]u8 {
	mut bytes := os.read_bytes(path)!
	if bytes.len == 0 { return error('cannot damage an empty fixture input') }
	bytes[bytes.len - 1] ^= 1
	os.write_file_array(path, bytes)!
	return bytes
}

fn check(helper string, arch string, original string, foreign_index string, state string) ! {
	os.mkdir(state)!
	mirror := '${state}/mirror/community/${arch}'
	os.mkdir_all(mirror)!
	os.cp('${original}/${index_cache_name}', '${mirror}/APKINDEX.tar.gz')!
	mut packages := os.ls(original)!.filter(it.ends_with('.apk'))
	packages.sort()
	if packages.len != 4 { return error('expected four retained TinyCC APKs') }
	for package in packages {
		os.cp('${original}/${package}', '${mirror}/${package}')!
	}
	repository := 'file://${mirror.split('/').map(urllib.path_escape(it)).join('/')}'
	cache := '${state}/cache'
	os.mkdir(cache)!
	cold := '${state}/cold'
	verified(run_prepare(helper, arch, repository, cache, cold)!)!
	for input in [index_cache_name, ...packages] {
		if os.read_bytes('${cache}/${input}')! != os.read_bytes('${original}/${input}')! {
			return error('authenticated cache bytes differ for ${input}')
		}
	}
	os.rename('${state}/mirror', '${state}/mirror-disabled')!
	offline := '${state}/offline'
	verified(run_prepare(helper, arch, repository, cache, offline)!)!
	for output in ['tcc-packages', 'alpine-tcc.json', ...packages.map('payloads/${it}.tar.gz')] {
		if os.read_bytes('${cold}/${output}')! != os.read_bytes('${offline}/${output}')! {
			return error('offline TinyCC preparation differed for ${output}')
		}
	}
	println('PASS cold and offline TinyCC preparation retained identical trusted inputs and outputs')

	index := '${cache}/${index_cache_name}'
	os.cp(foreign_index, index)!
	wrong := '${state}/wrong-index'
	refused(run_prepare(helper, arch, repository, cache, wrong)!, wrong, 'pinned public key')!
	os.cp('${original}/${index_cache_name}', index)!
	bad_index := damage(index)!
	damaged := '${state}/damaged-index'
	refused(run_prepare(helper, arch, repository, cache, damaged)!, damaged, 'RSA signature verification failed')!
	if os.read_bytes(index)! != bad_index {
		return error('the failed index check changed the cache')
	}
	os.cp('${original}/${index_cache_name}', index)!
	last := packages.filter(it.starts_with('tcc-libs-static-'))
	if last.len != 1 { return error('the static library APK is missing') }
	archive := '${cache}/${last[0]}'
	bad_package := damage(archive)!
	damaged_package := '${state}/damaged-package'
	refused(run_prepare(helper, arch, repository, cache, damaged_package)!, damaged_package,
		'Alpine TCC package checksum mismatch')!
	if os.read_bytes(archive)! != bad_package {
		return error('the failed APK check changed the cache')
	}
	println('PASS wrong signing key, modified signed index and modified APK denied before payload publication')
}

fn main() {
	if os.args.len != 6 {
		eprintln('Usage: signed-layer PREPARE_TOOL ARCH VERIFIED_DOWNLOADS OTHER_ARCH_SIGNED_INDEX NEW_STATE_DIR')
		exit(2)
	}
	check(os.abs_path(os.args[1]), os.args[2], os.abs_path(os.args[3]), os.abs_path(os.args[4]),
		os.abs_path(os.args[5])) or {
		eprintln('signed-layer: ${err}')
		exit(1)
	}
}
