// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module apkprovenance

import crypto.sha1
import crypto.sha256
import encoding.base64
import os
import sourcecommand
import tarstream

const max_apk_archive = 256 * 1024 * 1024
const max_apk_control = 4 * 1024 * 1024
const max_apk_payload = 1024 * 1024 * 1024

struct SignedPackage {
	repository string
	filename   string
	identity   string
}

fn signed_package(repository string, filename string, identity string) !SignedPackage {
	if repository !in ['main', 'community'] || !filename.ends_with('.apk') || !token(filename) {
		return error('invalid Alpine repository or package filename')
	}
	if !identity.starts_with('Q1') || identity.len != 30 {
		return error('missing or unsupported APKINDEX package identity for ${filename}')
	}
	encoded := identity[2..]
	digest := base64.decode(encoded)
	if digest.len != 20 || base64.encode(digest) != encoded {
		return error('invalid APKINDEX package identity for ${filename}')
	}
	return SignedPackage{repository, filename, identity}
}

pub fn signed_package_row(repository string, filename string, identity string) !string {
	package := signed_package(repository, filename, identity)!
	return '${package.repository}\t${package.filename}\t${package.identity}\n'
}

fn signed_selection(path string) ![]SignedPackage {
	text := index_snapshot(path, max_receipt_bytes, 'signed Alpine package selection')!.bytestr()
	if !text.ends_with('\n') { return error('truncated signed Alpine package selection') }
	mut result := []SignedPackage{}
	mut seen := map[string]bool{}
	for line in text.split_into_lines() {
		parts := line.split('\t')
		if parts.len != 3 || result.len >= max_packages {
			return error('invalid signed Alpine package selection')
		}
		package := signed_package(parts[0], parts[1], parts[2])!
		if package.filename in seen { return error('duplicate selected APK ${package.filename}') }
		seen[package.filename] = true
		result << package
	}
	if result.len == 0 { return error('empty signed Alpine package selection') }
	return result
}

fn apk_payload_hash(control_path string, package SignedPackage, architecture string) !string {
	mut reader := tarstream.open_concatenated_bounded(control_path, max_apk_control)!
	defer { reader.close() }
	mut expected := ''
	for {
		entry := reader.next() or {
			if err is tarstream.End { break }
			return err
		}
		if entry.name != '.PKGINFO' { continue }
		if expected != '' || !entry.regular() || entry.size <= 0 || entry.size > max_pkginfo {
			return error('invalid or repeated .PKGINFO in APK control member')
		}
		mut content := []u8{len: int(entry.size)}
		reader.read(mut content)!
		text := content.bytestr()
		info := pkginfo(text, package.repository, package.filename, '')!
		if !token(info.name) || !token(info.version) || info.archive != '${info.name}-${info.version}.apk'
			|| info.architecture !in [architecture, 'noarch'] {
			return error('APK metadata differs from the signed selection')
		}
		for line in text.split_into_lines() {
			if !line.starts_with('datahash = ') { continue }
			if expected != '' || !hexadecimal(line[11..], 64) {
				return error('invalid or repeated APK payload hash')
			}
			expected = line[11..]
		}
		if expected == '' { return error('missing APK payload hash') }
	}
	if expected == '' { return error('missing .PKGINFO in APK control member') }
	return expected
}

struct PackageVerifier {
	name string
	path string
}

fn verify_package(package SignedPackage, architecture string, archive_path string, payload_path string,
	work string, key PackageVerifier) ! {
	// Keep the compressed input in one snapshot. Cache files are never reopened
	// after verification, and only the authenticated data member is extracted.
	archive := index_snapshot(archive_path, max_apk_archive, 'selected Alpine APK')!
	signature_size := gzip_member_size(archive, max_signature_tar)!
	rest := archive[signature_size..]
	control_size := gzip_member_size(rest, max_apk_control)!
	control := rest[..control_size]
	if 'Q1' + base64.encode(sha1.sum(control)) != package.identity {
		return error('APK control digest differs from the signed repository index')
	}
	control_path := os.join_path(work, 'control.tar.gz')
	signature_archive := os.join_path(work, 'signature.tar.gz')
	os.write_file_array(control_path, control)!
	os.write_file_array(signature_archive, archive[..signature_size])!
	signature := alpine_signature(signature_archive, key.name, 'Alpine package')!
	verify_alpine_rsa(signature, key.path, os.join_path(work, 'signature'),
		control_path, 'Alpine package')!
	payload := rest[control_size..]
	expected := apk_payload_hash(control_path, package, architecture)!
	if sha256.sum(payload).hex() != expected { return error('APK payload SHA-256 mismatch') }
	if gzip_member_size(payload, max_apk_payload)! != payload.len {
		return error('unexpected bytes after the APK payload gzip member')
	}
	os.write_file_array(payload_path, payload)!
}

pub struct PackageKey {
pub:
	filename string
	path     string
	sha256   string
}

@[params]
pub struct VerifyPackageOptions {
pub:
	arch_prefixed_cache bool
	package_keys        []PackageKey
}

// selection is the private TSV emitted by alpine-resolve --with-apk-identities
// after authenticating the repository indexes. Only use the payload directory
// after success, when every selected archive has passed both trust checks.
pub fn verify_packages(architecture string, selection string, archives string, payloads string,
	key_path string, key_sha256 string, options VerifyPackageOptions) !int {
	if architecture !in ['aarch64', 'x86_64', 'x86'] { return error('unsupported Alpine architecture') }
	if payloads == '' { return error('missing new Alpine payload directory') }
	packages := signed_selection(selection)!
	key_name, key := pinned_alpine_key(key_path, key_sha256)!
	work := os.abs_path(sourcecommand.temporary('vinix-alpine-apk')!)
	defer { os.rmdir_all(work) or {} }
	default_key := PackageVerifier{key_name, os.join_path(work, 'key.pem')}
	os.write_file_array(default_key.path, key)!
	// An older official signer can be pinned for a specific selected archive
	// without extending trust to other packages or to repository indexes.
	mut package_keys := map[string]PackageVerifier{}
	for index, override in options.package_keys {
		if !override.filename.ends_with('.apk') || !token(override.filename) || override.filename in package_keys {
			return error('invalid or repeated Alpine package signing key override')
		}
		name, content := pinned_alpine_key(override.path, override.sha256)!
		alternate := PackageVerifier{name, os.join_path(work, 'package-key-${index}.pem')}
		os.write_file_array(alternate.path, content)!
		package_keys[override.filename] = alternate
	}
	payload_directory := os.abs_path(payloads)
	os.mkdir(payload_directory, mode: 0o700)!
	mut complete := false
	defer { if !complete { os.rmdir_all(payload_directory) or {} } }
	for package in packages {
		cache_name := if options.arch_prefixed_cache { '${architecture}_${package.filename}' } else { package.filename }
		verifier := package_keys[package.filename] or { default_key }
		verify_package(package, architecture, os.join_path(archives, cache_name),
			os.join_path(payload_directory, package.filename + '.tar.gz'), work, verifier) or {
			return error('${package.filename}: ${err}')
		}
	}
	complete = true
	return packages.len
}
