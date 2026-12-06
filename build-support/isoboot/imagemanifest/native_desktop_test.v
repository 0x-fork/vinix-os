// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import crypto.sha256
import json2
import nativedesktopprovenance
import os
import tarcore

fn fixture_native_receipt() nativedesktopprovenance.Receipt {
	vinix := nativedesktopprovenance.Source{
		commit:         'a'.repeat(40)
		archive_sha256: 'b'.repeat(64)
		license:        'GPL-2.0-or-later'
		license_sha256: 'c'.repeat(64)
	}
	mut files := []nativedesktopprovenance.File{}
	for path in nativedesktopprovenance.executable_paths {
		content := path.repeat(4)
		files << nativedesktopprovenance.File{
			path:   path
			kind:   'file'
			mode:   0o755
			bytes:  content.len
			sha256: sha256.hexhash(content)
		}
	}
	files << nativedesktopprovenance.File{
		path:   nativedesktopprovenance.boot_link
		kind:   'symlink'
		target: '../bin/vinix-diagnostics'
	}
	return nativedesktopprovenance.Receipt{
		format:                   1
		architecture:             'aarch64'
		source_date_epoch:        1796198610
		vinix:                    vinix
		ui2:                      nativedesktopprovenance.Source{ ...vinix, license: 'MIT' }
		sysroot_sha256:           'd'.repeat(64)
		v_runtime_sha256:         'e'.repeat(64)
		clang_sha256:             'f'.repeat(64)
		linker_sha256:            '0'.repeat(64)
		strip_sha256:             '1'.repeat(64)
		host_cc_sha256:           '2'.repeat(64)
		qualified_overlay_sha256: '3'.repeat(64)
		files:                    files
	}
}

fn fixture_native_archive(output string, text string, change string) ! {
	mut archive := tarcore.create_gzip(output)!
	defer { archive.close() }
	for index, path in nativedesktopprovenance.executable_paths {
		mut content := path.repeat(4)
		mut member := tarcore.Member{ name: path[1..], mode: 0o755, size: content.len }
		if index == 0 {
			match change {
				'bytes' { content = 'x'.repeat(content.len) }
				'mode' { member.mode = 0o644 }
				'hardlink' {
					member.kind = `1`
					member.linkname = 'usr/bin/vinix-session'
					member.size = 0
					content = ''
				}
				'missing' { continue }
				else {}
			}
		}
		archive.add(member, content.bytes())!
	}
	link := nativedesktopprovenance.boot_link
	archive.add(tarcore.Member{
		name:     link[1..]
		kind:     `2`
		linkname: if change == 'target' {
			'../bin/vinix-session'
		} else {
			'../bin/vinix-diagnostics'
		}
	}, []u8{})!
	receipt := nativedesktopprovenance.receipt_path
	if change == 'receipt symlink' {
		archive.add(tarcore.Member{ name: receipt[1..], kind: `2`, linkname: 'elsewhere' }, []u8{})!
	} else if text != '' {
		archive.add(tarcore.Member{ name: receipt[1..], size: text.len }, text.bytes())!
		if change == 'duplicate receipt' {
			archive.add(tarcore.Member{ name: '.' + receipt, size: text.len }, text.bytes())!
		}
	}
	archive.finish()!
	archive.close_checked()!
}

fn test_native_receipt_binds_initramfs_members() ! {
	work := workspace()!
	defer { os.rmdir_all(work) or {} }
	path := work + '/initramfs.tar.gz'
	receipt := fixture_native_receipt()
	canonical := json2.encode(receipt) + '\n'
	fixture_native_archive(path, canonical, '')!
	image := capture_archive(path, Artifact{}, 'aarch64', none)!
	layer := image.native_desktop or { return error('missing native desktop provenance') }
	assert layer.receipt_sha256 == sha256.hexhash(canonical)
	assert layer.receipt.vinix.license == 'GPL-2.0-or-later'
	assert layer.receipt.ui2.license == 'MIT'
	assert layer.receipt.files.len == 6

	for change in ['bytes', 'mode', 'missing', 'hardlink', 'target', 'receipt symlink',
		'duplicate receipt'] {
		fixture_native_archive(path, canonical, change)!
		mut refused := false
		capture_archive(path, Artifact{}, 'aarch64', none) or {
			refused = err.msg().contains('native desktop') || err.msg().contains('duplicate initramfs path')
		}
		assert refused, change
	}
	for invalid in [canonical + '\n', json2.encode(nativedesktopprovenance.Receipt{
		...receipt
		architecture: 'x86_64'
	}) + '\n', canonical.replace(receipt.sysroot_sha256, 'invalid'),
		'x'.repeat(nativedesktopprovenance.max_receipt_bytes + 1)] {
		fixture_native_archive(path, invalid, '')!
		mut refused := false
		capture_archive(path, Artifact{}, 'aarch64', none) or { refused = true }
		assert refused
	}

	fixture_native_archive(path, '', '')!
	legacy := capture_archive(path, Artifact{}, 'aarch64', none)!
	assert !json2.encode(legacy).contains('"native_desktop"')
}

fn test_release_desktop_rejects_codex_x_servers_and_missing_apps() ! {
	mut members := ['/usr/bin/fusecode', '/usr/libexec/vinix-fusecode/fusecode', '/usr/bin/vendetta',
		'/usr/libexec/vinix-vendetta/vendetta', '/usr/bin/vox',
		'/usr/libexec/vinix-vox/root/usr/bin/vox', '/usr/bin/witty', '/usr/bin/rg'].map(Member{
		path: it
		type: 'file'
		mode: 0o755
	})
	members << Member{
		path: '/usr/libexec/vinix-fusecode/lib/libX11.so.6'
		type: 'symlink'
	}
	check_release_desktop(Image{ members: members }, '')!
	for unexpected in ['/usr/bin/codex', '/usr/lib/codex/bin/codex-exec-server', '/usr/bin/Xvfb',
		'/usr/libexec/Xorg'] {
		mut extra := members.clone()
		extra << Member{ path: unexpected, type: 'file', mode: 0o755 }
		check_release_desktop(Image{ members: extra }, '') or {
			assert err.msg().contains(unexpected)
			continue
		}
		return error('unexpected release member was accepted')
	}
	check_release_desktop(Image{ members: members[1..].clone() }, '') or {
		assert err.msg().contains('missing native desktop executable /usr/bin/fusecode')
		return
	}
	return error('release without FuseCode was accepted')
}

fn test_release_desktop_requires_the_steam_bootstrap_and_host() ! {
	mut members := ['/usr/bin/fusecode', '/usr/libexec/vinix-fusecode/fusecode', '/usr/bin/vendetta',
		'/usr/libexec/vinix-vendetta/vendetta', '/usr/bin/vox',
		'/usr/libexec/vinix-vox/root/usr/bin/vox', '/usr/bin/witty', '/usr/bin/rg',
		'/usr/bin/steam', '/usr/bin/steam-hosted', '/usr/bin/steam-smoke',
		'/usr/bin/qemu-i386', '/usr/bin/qemu-x86_64', '/usr/bin/Xvfb', '/usr/bin/Xvfb-glx',
		'/usr/bin/vinix-wine-host',
		'/usr/libexec/vinix-steam/bin/bash',
		'/usr/libexec/vinix-steam/bin/steamrt-direct/_v2-entry-point'].map(Member{
		path: it
		type: 'file'
		mode: 0o755
	})
	members << Member{
		path: '/lib64/ld-linux-x86-64.so.2'
		type: 'symlink'
	}
	members << Member{
		path: '/usr/bin/env'
		type: 'symlink'
	}
	members << Member{
		path: '/usr/lib/liblzma.so.5'
		type: 'symlink'
	}
	mut missing := false
	check_release_desktop(Image{ members: members }, 'x86_64') or {
		assert err.msg().contains('Steam bootstrap archive')
		missing = true
	}
	assert missing
	members << Member{
		path: '/usr/lib/steam/bootstraplinux_ubuntu12_32.tar.xz'
		type: 'file'
		bytes: 19
	}
	check_release_desktop(Image{ members: members }, 'aarch64')!
	check_release_desktop(Image{ members: members }, 'x86_64')!
	without_host := members.filter(it.path != '/usr/bin/vinix-wine-host')
	check_release_desktop(Image{ members: without_host }, 'aarch64') or {
		assert err.msg().contains('/usr/bin/vinix-wine-host')
		return
	}
	return error('release without the Steam X11 host was accepted')
}
