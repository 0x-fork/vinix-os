// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import cachekey
import json2
import net.urllib
import os
import sourcecommand

const cached_index = 'legacy-glx-main-APKINDEX.tar.gz'
const apks = ['mesa-dri-gallium-24.0.9-r1.apk', 'mesa-gl-24.0.9-r1.apk', 'mesa-glapi-24.0.9-r1.apk',
	'llvm17-libs-17.0.6-r2.apk']

fn invoke(builder string, arch string, repository string, cache string, work string,
	proof string, name string) !sourcecommand.Output {
	output := os.join_path(work, name)
	os.mkdir(output)!
	result := sourcecommand.capture([builder, arch, repository, cache, output], os.environ(),
		240, 128 * 1024, unsafe { nil })!
	os.write_file(os.join_path(proof, name + '.json'), json2.encode(result))!
	return result
}

fn verified(result sourcecommand.Output) ! {
	if result.status != 0 || !result.stdout.contains('verified 4 pinned Alpine legacy GLX packages') {
		return error('legacy GLX build did not authenticate all four APKs: ${result.stderr}')
	}
}

fn refused(result sourcecommand.Output, work string, name string, reason string) ! {
	if result.status != 1 || !result.stderr.contains(reason) || os.exists('${work}/${name}/staging')
		|| os.exists('${work}/${name}/payloads') || os.exists('${work}/${name}/alpine-x11-legacy-glx.json') {
		return error('${name}: invalid legacy GLX input reached staging: ${result.stdout} ${result.stderr}')
	}
}

fn damage(path string) ! {
	mut bytes := os.read_bytes(path)!
	if bytes.len < 32 { return error('truncated fixture input') }
	bytes[bytes.len - 24] ^= 1
	os.write_file_array(path, bytes)!
}

fn qualify(builder string, arch string, original string, index string, other_index string, proof string) ! {
	os.mkdir(proof)!
	work := '${proof}/scratch'
	cache := '${work}/downloads'
	os.mkdir_all(cache)!
	defer { os.rmdir_all(work) or {} }
	mirror := '${work}/mirror with spaces/main/${arch}'
	repository := 'file://${mirror.split('/').map(urllib.path_escape(it)).join('/')}'
	unsigned := 'main_APKINDEX'
	os.write_file('${cache}/${unsigned}', 'unpacked X11 index must not be used for GLX\n')!
	before := cachekey.content_key([cache], false)!
	refused(invoke(builder, arch, repository, cache, work, proof, 'unsigned')!, work, 'unsigned', 'curl:')!
	if cachekey.content_key([cache], false)! != before {
		return error('the missing signed index changed the prior cache')
	}
	os.mkdir_all(mirror)!
	os.symlink(index, '${mirror}/APKINDEX.tar.gz')!
	for name in apks {
		os.symlink(os.join_path(original, name), os.join_path(mirror, name))!
	}
	cold := '${work}/cold'
	verified(invoke(builder, arch, repository, cache, work, proof, 'cold')!)!
	for name in apks {
		if cachekey.content_key(['${cache}/${name}'], false)! !=
			cachekey.content_key(['${original}/${name}'], false)! {
			return error('cold build cached different APK bytes or modes: ${name}')
		}
	}
	if os.read_bytes('${cache}/${cached_index}')! != os.read_bytes(index)! {
		return error('cold build cached a different signed index')
	}
	staged_tree := cachekey.content_key([cold + '/staging'], false)!
	selection := os.read_file(cold + '/legacy-glx-packages')!
	receipt := os.read_file(cold + '/alpine-x11-legacy-glx.json')!
	os.write_file(proof + '/legacy-glx-packages', selection)!
	os.write_file(proof + '/alpine-x11-legacy-glx.json', receipt)!
	os.cp(cold + '/staging/usr/lib/libGL.so.1.2.0', proof + '/libGL.so.1.2.0')!
	os.rmdir_all(cold)!
	os.rename('${work}/mirror with spaces', '${work}/offline mirror')!
	offline := '${work}/offline'
	verified(invoke(builder, arch, repository, cache, work, proof, 'offline')!)!
	if staged_tree != cachekey.content_key([offline + '/staging'], false)!
		|| selection != os.read_file(offline + '/legacy-glx-packages')!
		|| receipt != os.read_file(offline + '/alpine-x11-legacy-glx.json')! {
		return error('the offline build failed to reproduce the cold staging tree, selection or receipt')
	}
	os.rmdir_all(offline)!
	println('PASS ${arch} cold and offline preparation reproduced the verified staging tree and receipt')

	signed := '${cache}/${cached_index}'
	os.cp(other_index, signed)!
	refused(invoke(builder, arch, repository, cache, work, proof, 'wrong-key')!, work, 'wrong-key', 'pinned public key')!
	os.cp(index, signed)!
	damage(signed)!
	refused(invoke(builder, arch, repository, cache, work, proof, 'changed-index')!, work, 'changed-index',
		'RSA signature verification failed')!
	os.cp(index, signed)!
	damage('${cache}/${apks.last()}')!
	damaged := cachekey.content_key([cache], false)!
	refused(invoke(builder, arch, repository, cache, work, proof, 'changed-apk')!, work, 'changed-apk',
		'legacy GLX package checksum mismatch')!
	if cachekey.content_key([cache], false)! != damaged {
		return error('rejected input changed the existing download cache')
	}
	println('PASS ${arch} unsigned cache, wrong key, changed index and changed final APK refused before extraction')
}

fn main() {
	if os.args.len != 7 {
		eprintln('Usage: signed-legacy-glx BUILDER ARCH ORIGINAL_APKS SIGNED_INDEX OTHER_ARCH_INDEX EVIDENCE_DIR')
		exit(2)
	}
	qualify(os.abs_path(os.args[1]), os.args[2], os.abs_path(os.args[3]), os.abs_path(os.args[4]),
		os.abs_path(os.args[5]), os.abs_path(os.args[6])) or {
		eprintln('signed-legacy-glx: ${err}')
		exit(1)
	}
}
