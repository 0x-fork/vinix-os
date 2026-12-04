// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import apkprovenance
import cachekey
import json2
import net.urllib
import os
import sourcecommand

const cached_index = 'x11-community-APKINDEX.tar.gz'
const plain_index = 'community_APKINDEX'
const legacy_index = 'legacy-glx-main-APKINDEX.tar.gz'
const mirror_root = 'https://dl-cdn.alpinelinux.org/alpine/v3.21'

fn invoke(builder string, arch string, repository string, cache string, work string,
	proof string, name string) !sourcecommand.Output {
	output := '${work}/${name}'
	os.mkdir(output)!
	result := sourcecommand.capture([builder, arch, repository, cache, output], os.environ(),
		240, 128 * 1024, unsafe { nil })!
	os.write_file('${proof}/${name}.json', json2.encode(result))!
	return result
}

fn verified(result sourcecommand.Output) ! {
	if result.status != 0 || !result.stdout.contains('verified 15 Alpine X11 community packages') {
		return error('X11 preparation did not verify all 15 packages: ${result.stdout} ${result.stderr}')
	}
}

fn refused(result sourcecommand.Output, work string, name string, reason string) ! {
	if result.status != 1 || !result.stderr.contains(reason) || os.exists('${work}/${name}/payloads')
		|| os.exists('${work}/${name}/packages') {
		return error('${name}: invalid X11 community input reached extraction: ${result.stdout} ${result.stderr}')
	}
}

fn damage(path string) ! {
	mut bytes := os.read_bytes(path)!
	if bytes.len < 32 { return error('truncated fixture input') }
	bytes[bytes.len - 24] ^= 1
	os.write_file_array(path, bytes)!
}

fn retain_production_receipt(arch string, original string, historical_selection string,
	historical_receipt string, cold string, proof string) ! {
	archives := '${cold}/archives'
	mut selection := ''
	for line in os.read_lines(historical_selection)! {
		if !line.starts_with('main\t') { continue }
		filename := line.all_after('\t')
		os.link('${original}/${filename}', '${archives}/${filename}') or {
			os.cp('${original}/${filename}', '${archives}/${filename}')!
		}
		selection += '${line}\n'
	}
	selection += os.read_file('${cold}/packages')!
	if selection != os.read_file(historical_selection)! {
		return error('authenticated X11 preparation changed the original combined selection')
	}
	os.write_file('${proof}/packages', selection)!
	receipt := apkprovenance.record(arch, mirror_root, '${proof}/packages', archives)!
	if receipt != os.read_file(historical_receipt)! {
		return error('X11 preparation changed the original combined receipt')
	}
	os.write_file('${proof}/alpine-x11.json', receipt)!
	for name in ['xauth', 'xclock'] {
		package := selection.split_into_lines().filter(it.starts_with('community\t${name}-'))
		if package.len != 1 { return error('missing community fixture APK for ${name}') }
		payload := '${cold}/payloads/${package[0].all_after('\t')}.tar.gz'
		result := sourcecommand.capture(['tar', '-xzf', payload, '-C', proof, 'usr/bin/${name}'],
			os.environ(), 60, 128 * 1024, unsafe { nil })!
		if result.status != 0 { return error('extracting authenticated ${name}: ${result.stderr}') }
	}
}

fn qualify(builder string, arch string, original string, historical_selection string,
	historical_receipt string, index string, other_index string, proof string) ! {
	os.mkdir(proof)!
	work := '${proof}/scratch'
	cache := '${work}/downloads'
	os.mkdir_all(cache)!
	defer { os.rmdir_all(work) or {} }
	mirror := '${work}/mirror with spaces/community/${arch}'
	repository := 'file://${mirror.split('/').map(urllib.path_escape(it)).join('/')}'
	unsigned := '${cache}/${plain_index}'
	os.cp('${original}/${plain_index}', unsigned)!
	before := cachekey.content_key([cache], false)!
	refused(invoke(builder, arch, repository, cache, work, proof, 'unsigned')!, work, 'unsigned', 'curl:')!
	if cachekey.content_key([cache], false)! != before {
		return error('the missing signed index changed the prior cache')
	}
	os.mkdir_all(mirror)!
	os.symlink(index, '${mirror}/APKINDEX.tar.gz')!
	rows := os.read_lines(historical_selection)!.filter(it.starts_with('community\t'))
	if rows.len != 15 { return error('invalid historical X11 community selection') }
	names := rows.map(it.all_after('\t'))
	for name in names {
		os.symlink('${original}/${name}', '${mirror}/${name}')!
	}
	cold := '${work}/cold'
	verified(invoke(builder, arch, repository, cache, work, proof, 'cold')!)!
	for name in [cached_index, ...names] {
		source := if name == cached_index { index } else { '${original}/${name}' }
		if os.read_bytes('${cache}/${name}')! != os.read_bytes(source)! {
			return error('cold build cached different input bytes: ${name}')
		}
	}
	payloads := cachekey.content_key(['${cold}/payloads'], false)!
	selection := os.read_file('${cold}/packages')!
	if selection != rows.join_lines() + '\n' {
		return error('different historical X11 community selection')
	}
	identities := os.read_file('${cold}/package-identities')!
	os.write_file('${proof}/community-package-identities', identities)!
	retain_production_receipt(arch, original, historical_selection, historical_receipt, cold, proof)!
	os.rmdir_all(cold)!
	os.rename('${work}/mirror with spaces', '${work}/offline mirror')!
	os.rm(unsigned)!
	offline := '${work}/offline'
	verified(invoke(builder, arch, repository, cache, work, proof, 'offline')!)!
	if payloads != cachekey.content_key(['${offline}/payloads'], false)!
		|| selection != os.read_file('${offline}/packages')! || identities != os.read_file('${offline}/package-identities')! {
		return error('offline preparation did not reproduce the cold payloads, selection and identities')
	}
	println('PASS ${arch} cold and offline preparation reproduced the 15 community choices and the historical 123-package receipt')

	os.cp('${original}/${plain_index}', unsigned)!
	signed := '${cache}/${cached_index}'
	os.cp(other_index, signed)!
	refused(invoke(builder, arch, repository, cache, work, proof, 'wrong-key')!, work, 'wrong-key', 'pinned public key')!
	os.cp(index, signed)!
	damage(signed)!
	refused(invoke(builder, arch, repository, cache, work, proof, 'changed-index')!, work,
		'changed-index', 'RSA signature verification failed')!
	os.cp(index, signed)!
	legacy := os.read_file(unsigned)!
	os.write_file(unsigned, legacy.replace_once('\nP:xauth\nV:1.1.3-r0\n', '\nP:xauth\nV:1.1.3-r9\n'))!
	refused(invoke(builder, arch, repository, cache, work, proof, 'changed-selection')!, work,
		'changed-selection', 'changes the cached selection')!
	os.write_file(unsigned, legacy)!
	damage('${cache}/${names.last()}')!
	damaged := cachekey.content_key([cache], false)!
	refused(invoke(builder, arch, repository, cache, work, proof, 'changed-apk')!, work,
		'changed-apk', 'APK payload SHA-256 mismatch')!
	if cachekey.content_key([cache], false)! != damaged {
		return error('rejected input changed the existing download cache')
	}
	println('PASS ${arch} unsigned cache, wrong key, changed index, changed selection and changed final APK refused before extraction')
}

fn qualify_production_refusal(script string, legacy_inputs string, previous_stage string,
	other_index string, proof string) ! {
	os.mkdir(proof)!
	work := '${proof}/build'
	cache := '${work}/downloads'
	os.mkdir_all(cache)!
	defer { os.rmdir_all(work) or {} }
	for path in os.ls(legacy_inputs)! {
		if path == legacy_index || path.ends_with('.apk') {
			os.cp('${legacy_inputs}/${path}', '${cache}/${path}')!
		}
	}
	os.cp(other_index, '${cache}/${cached_index}')!
	staged := '${work}/staging/usr/share/vinix/provenance'
	os.mkdir_all(staged)!
	for name in ['alpine-x11.json', 'alpine-x11-legacy-glx.json'] {
		os.cp('${previous_stage}/${name}', '${staged}/${name}')!
	}
	before := cachekey.content_key([cache, staged], false)!
	mut environment := os.environ()
	environment.delete('VINIX_ARCH')
	environment['VINIX_X11_BUILD_DIR'] = work
	environment['VINIX_USERLAND_STAGING'] = '${work}/unused'
	os.mkdir_all('${work}/unused/usr/lib/gcc/aarch64-alpine-linux-musl')!
	os.mkdir_all('${work}/unused/usr/lib/gcc/x86_64-alpine-linux-musl')!
	result := sourcecommand.capture([script], environment, 240, 128 * 1024, unsafe { nil })!
	os.write_file('${proof}/wrong-key.json', json2.encode(result))!
	if result.status != 1 || !result.stdout.contains('verified 4 pinned Alpine legacy GLX packages')
		|| !result.stderr.contains('pinned public key') || os.ls('${work}/sysroot')!.len != 0
		|| cachekey.content_key([cache, staged], false)! != before {
		return error('the production X11 builder must refuse the wrong community key before changing the prior stage or cache: ${result.stdout} ${result.stderr}')
	}
	println('PASS ${os.file_name(script)} kept the prior receipts, download cache and empty sysroot after rejecting the community signing key')
}

fn main() {
	if os.args.len == 7 && os.args[1] == '--production-refusal' {
		qualify_production_refusal(os.abs_path(os.args[2]), os.abs_path(os.args[3]),
			os.abs_path(os.args[4]), os.abs_path(os.args[5]), os.abs_path(os.args[6])) or {
			eprintln('signed-community: ${err}')
			exit(1)
		}
		return
	}
	if os.args.len != 9 {
		eprintln('Usage: signed-community BUILDER ARCH ORIGINAL_APKS HISTORICAL_SELECTION HISTORICAL_RECEIPT SIGNED_INDEX OTHER_ARCH_INDEX EVIDENCE_DIR')
		eprintln('       signed-community --production-refusal X11_SCRIPT LEGACY_INPUTS PRIOR_RECEIPTS OTHER_ARCH_INDEX EVIDENCE_DIR')
		exit(2)
	}
	qualify(os.abs_path(os.args[1]), os.args[2], os.abs_path(os.args[3]), os.abs_path(os.args[4]),
		os.abs_path(os.args[5]), os.abs_path(os.args[6]), os.abs_path(os.args[7]), os.abs_path(os.args[8])) or {
		eprintln('signed-community: ${err}')
		exit(1)
	}
}
