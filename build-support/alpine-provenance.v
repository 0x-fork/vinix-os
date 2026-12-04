// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import apkprovenance
import cachecli
import json2
import os

const verify_packages_usage = 'alpine-provenance verify-packages ARCH SIGNED_SELECTION APK_DIRECTORY NEW_PAYLOAD_DIRECTORY ALPINE_KEY.rsa.pub KEY_SHA256 [--package-key APK KEY SHA256 ...]'

fn stage(staging string, member string, content string) ! {
	if staging == '' || !os.is_dir(staging) {
		return error('expected an existing staging directory')
	}
	destination := staging.trim_right('/') + member
	cachecli.publish(destination, content)!
	os.chmod(destination, 0o644)!
}

fn run(args []string) ! {
	if args.len > 0 && args[0] == 'verify-packages' {
		if args.len < 7 || (args.len - 7) % 4 != 0 {
			return error_with_code('Usage: ${verify_packages_usage}', 2)
		}
		mut package_keys := []apkprovenance.PackageKey{}
		for position := 7; position < args.len; position += 4 {
			if args[position] != '--package-key' { return error_with_code('Usage: ${verify_packages_usage}', 2) }
			package_keys << apkprovenance.PackageKey{args[position + 1], args[position + 2], args[position + 3]}
		}
		count := apkprovenance.verify_packages(args[1], args[2], args[3], args[4], args[5], args[6],
			package_keys: package_keys)!
		println('verified ${count} selected Alpine packages')
		return
	}
	if args.len > 0 && args[0] == 'verify-index' {
		if args.len != 4 {
			return error_with_code('Usage: alpine-provenance verify-index APKINDEX.tar.gz ALPINE_KEY.rsa.pub KEY_SHA256', 2)
		}
		println(json2.encode(apkprovenance.verify_signed_index(args[1], args[2], args[3])!))
		return
	}
	if args.len == 4 {
		print(apkprovenance.record(args[0], args[1], args[2], args[3])!)
		return
	}
	if args.len == 6 && args[0] == 'stage-minirootfs' {
		stage(args[1], apkprovenance.minirootfs_receipt_path,
			apkprovenance.record_minirootfs(args[2], args[3], args[4], args[5])!)!
		return
	}
	if args.len != 7 || args[0] != 'stage' {
		return error_with_code('Usage: alpine-provenance ARCH MIRROR PACKAGE_SELECTION DOWNLOAD_DIRECTORY\n       alpine-provenance stage network|toolchain|developer-tools|utilities|x11|x11-legacy-glx|ruby|go|java|firefox|python|chromium|libreoffice|qemu-system|qemu-user|tcc|hyprland|docker|minecraft STAGING ARCH MIRROR PACKAGE_SELECTION DOWNLOAD_DIRECTORY\n       alpine-provenance stage-minirootfs STAGING ARCH MIRROR ARCHIVE SHA256\n       alpine-provenance verify-index APKINDEX.tar.gz ALPINE_KEY.rsa.pub KEY_SHA256\n       ${verify_packages_usage}', 2)
	}
	member := match args[1] {
		'network' { apkprovenance.network_receipt_path }
		'toolchain' { apkprovenance.toolchain_receipt_path }
		'developer-tools' { apkprovenance.developer_tools_receipt_path }
		'utilities' { apkprovenance.utilities_receipt_path }
		'x11' { apkprovenance.x11_receipt_path }
		'x11-legacy-glx' { apkprovenance.x11_legacy_glx_receipt_path }
		'ruby' { apkprovenance.ruby_receipt_path }
		'go' { apkprovenance.go_receipt_path }
		'java' { apkprovenance.java_receipt_path }
		'firefox' { apkprovenance.firefox_receipt_path }
		'python' { apkprovenance.python_receipt_path }
		'chromium' { apkprovenance.chromium_receipt_path }
		'libreoffice' { apkprovenance.libreoffice_receipt_path }
		'qemu-system' { apkprovenance.qemu_system_receipt_path }
		'qemu-user' { apkprovenance.qemu_user_receipt_path }
		'tcc' { apkprovenance.tcc_receipt_path }
		'hyprland' { apkprovenance.hyprland_receipt_path }
		'docker' { apkprovenance.docker_receipt_path }
		'minecraft' { apkprovenance.minecraft_receipt_path }
		else { return error_with_code('expected network, toolchain, developer-tools, utilities, x11, x11-legacy-glx, ruby, go, java, firefox, python, chromium, libreoffice, qemu-system, qemu-user, tcc, hyprland, docker or minecraft', 2) }
	}
	stage(args[2], member, apkprovenance.record(args[3], args[4], args[5], args[6],
		arch_prefixed_cache: args[1] == 'qemu-user'
	)!)!
}

fn main() {
	run(os.args[1..]) or {
		eprintln('alpine-provenance: ${err}')
		exit(if err.code() == 2 { 2 } else { 1 })
	}
}
