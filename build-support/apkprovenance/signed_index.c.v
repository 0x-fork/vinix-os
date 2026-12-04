// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module apkprovenance

import crypto.sha256
import os
import sourcecommand
import tarstream

#flag -lz
#include <zlib.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

@[typedef]
struct C.z_stream {
mut:
	next_in   &u8
	avail_in  u32
	next_out  &u8
	avail_out u32
	total_out u64
}

fn C.zlibVersion() &char
fn C.inflateInit2_(&C.z_stream, i32, &char, i32) i32
fn C.inflate(&C.z_stream, i32) i32
fn C.inflateEnd(&C.z_stream) i32

const max_index_archive = 32 * 1024 * 1024
const max_index_tar = 64 * 1024 * 1024
const max_signature_tar = 32 * 1024
const max_key_bytes = 16 * 1024

pub struct IndexVerification {
pub:
	format               int = 1
	index_archive_sha256 string
	signed_member_sha256 string
	apkindex_sha256      string
	apkindex_bytes       i64
	signature_algorithm  string
	signing_key          string
	signing_key_sha256   string
}

fn index_snapshot(path string, maximum int, label string) ![]u8 {
	if path == '' || path.contains('\x00') {
		return error('invalid ${label} path')
	}
	fd := C.open(path.str, C.O_RDONLY | C.O_CLOEXEC | C.O_NONBLOCK)
	if fd < 0 { return error('cannot open ${label}: ${os.error_posix()}') }
	defer { C.close(fd) }
	mut info := C.stat{}
	if C.fstat(fd, &info) != 0 || info.st_mode & 0o170000 != 0o100000 {
		return error('${label} must be a regular file')
	}
	if info.st_size <= 0 || info.st_size > maximum {
		return error('${label} is empty or exceeds its size limit')
	}
	mut bytes := []u8{cap: int(info.st_size)}
	mut buffer := []u8{len: 64 * 1024}
	for {
		count := C.read(fd, buffer.data, u64(buffer.len))
		if count < 0 {
			if C.errno == C.EINTR { continue }
			return os.error_posix()
		}
		if count == 0 { break }
		if count > maximum - bytes.len { return error('${label} exceeds its size limit') }
		bytes << buffer[..int(count)]
	}
	if bytes.len != info.st_size { return error('${label} changed size while reading') }
	return bytes
}

// zlib stops at the exact end of each member after checking its trailer.
fn gzip_member_size(data []u8, maximum int) !int {
	mut stream := C.z_stream{ next_in: data.data, avail_in: u32(data.len) }
	if C.inflateInit2_(&stream, 15 + 16, C.zlibVersion(), i32(sizeof(C.z_stream))) != C.Z_OK {
		return error('cannot initialize Alpine gzip reader')
	}
	defer { C.inflateEnd(&stream) }
	mut buffer := []u8{len: 64 * 1024}
	for {
		stream.next_out = buffer.data
		stream.avail_out = u32(buffer.len)
		code := C.inflate(&stream, C.Z_NO_FLUSH)
		if stream.total_out > u64(maximum) {
			return error('Alpine gzip member exceeds its expanded size limit')
		}
		match code {
			C.Z_STREAM_END { return data.len - int(stream.avail_in) }
			C.Z_OK {}
			else { return error('invalid or truncated Alpine gzip member') }
		}
	}
	return error('invalid Alpine gzip member')
}

struct AlpineSignature {
	algorithm string
	digest    string
	bytes     []u8
}

fn alpine_signature(path string, key_name string, label string) !AlpineSignature {
	mut reader := tarstream.open_concatenated_bounded(path, max_signature_tar)!
	defer { reader.close() }
	entry := reader.next()!
	algorithm := entry.name.all_after('.SIGN.').all_before('.')
	digest := match algorithm {
		'RSA' { '-sha1' }
		'RSA256' { '-sha256' }
		else { return error('unsupported ${label} signature algorithm') }
	}
	if entry.name != '.SIGN.${algorithm}.${key_name}' {
		return error('${label} signature does not name the pinned public key')
	}
	if !entry.regular() || entry.size <= 0 || entry.size > max_key_bytes {
		return error('invalid ${label} signature entry')
	}
	mut bytes := []u8{len: int(entry.size)}
	reader.read(mut bytes)!
	reader.next() or {
		if err is tarstream.End { return AlpineSignature{algorithm, digest, bytes} }
		return err
	}
	return error('${label} signature member must contain exactly one signature')
}

fn verify_alpine_rsa(signature AlpineSignature, key_path string, signature_path string, compressed_path string,
	label string) ! {
	os.write_file_array(signature_path, signature.bytes)!
	result := sourcecommand.capture(['openssl', 'dgst', signature.digest, '-verify', key_path,
		'-sigopt', 'rsa_padding_mode:pkcs1', '-signature', signature_path, compressed_path],
		os.environ(), 10, 4096, unsafe { nil })!
	if result.status != 0 { return error('${label} RSA signature verification failed') }
}

fn index_payload(path string, include_content bool) !(i64, string, []u8) {
	mut reader := tarstream.open_concatenated_bounded(path, max_signature_tar)!
	defer { reader.close() }
	mut bytes := i64(0)
	mut digest := ''
	mut content := []u8{}
	mut description := false
	for {
		entry := reader.next() or {
			if err is tarstream.End { break }
			return err
		}
		if !entry.regular() || entry.size < 0 || entry.size > max_index_tar {
			return error('invalid Alpine index payload entry')
		}
		match entry.name {
			'DESCRIPTION' {
				if description || entry.size > max_signature_tar {
					return error('invalid or repeated Alpine index description')
				}
				description = true
			}
			'APKINDEX' {
				if bytes != 0 || entry.size == 0 {
					return error('empty or repeated Alpine APKINDEX entry')
				}
				bytes = entry.size
				if include_content {
					content = []u8{len: int(bytes)}
					reader.read(mut content)!
					digest = sha256.sum(content).hex()
				} else {
					digest = reader.digest()!
				}
			}
			else { return error('unexpected entry in Alpine index payload') }
		}
	}
	if bytes == 0 { return error('missing Alpine APKINDEX entry') }
	return bytes, digest, content
}

pub fn verify_signed_index(archive_path string, key_path string, key_sha256 string) !IndexVerification {
	verification, _ := signed_index(archive_path, key_path, key_sha256, false)!
	return verification
}

// Read the APKINDEX entry from the same verified archive snapshot used for the
// signature check, ready for direct parsing.
pub fn read_signed_index(archive_path string, key_path string, key_sha256 string) !string {
	_, content := signed_index(archive_path, key_path, key_sha256, true)!
	return content.bytestr()
}

fn pinned_alpine_key(key_path string, key_sha256 string) !(string, []u8) {
	if !hexadecimal(key_sha256, 64) {
		return error('pinned Alpine public key SHA-256 must be 64 lowercase hex digits')
	}
	key_name := os.file_name(key_path)
	if !key_name.ends_with('.rsa.pub') || key_name.len > 84
		|| !key_name.bytes().all(it.is_alnum() || it in [`@`, `-`, `_`, `.`]) {
		return error('expected the official Alpine RSA public key filename')
	}
	key := index_snapshot(key_path, max_key_bytes, 'Alpine public key')!
	if sha256.sum(key).hex() != key_sha256 {
		return error('Alpine public key SHA-256 pin mismatch')
	}
	return key_name, key
}

// Read both inputs once. Every hash and the RSA verification then use those
// exact bytes, even if a mirror cache or the key path is replaced concurrently.
fn signed_index(archive_path string, key_path string, key_sha256 string, include_content bool) !(IndexVerification, []u8) {
	key_name, key := pinned_alpine_key(key_path, key_sha256)!
	archive := index_snapshot(archive_path, max_index_archive, 'Alpine index archive')!
	signature_size := gzip_member_size(archive, max_signature_tar)!
	if signature_size == archive.len { return error('missing signed Alpine index gzip member') }
	signed := archive[signature_size..]

	// OpenSSL and the shared tar reader use paths in this private workspace.
	work := os.abs_path(sourcecommand.temporary('vinix-alpine-index')!)
	defer { os.rmdir_all(work) or {} }
	signature_archive := os.join_path(work, 'signature.tar.gz')
	os.write_file_array(signature_archive, archive[..signature_size])!
	signature := alpine_signature(signature_archive, key_name, 'Alpine index')!

	key_copy := os.join_path(work, 'key.pem')
	signature_copy := os.join_path(work, 'signature')
	signed_copy := os.join_path(work, 'index.tar.gz')
	os.write_file_array(key_copy, key)!
	os.write_file_array(signed_copy, signed)!
	verify_alpine_rsa(signature, key_copy, signature_copy, signed_copy, 'Alpine index')!
	if gzip_member_size(signed, max_index_tar)! != signed.len {
		return error('unexpected data after the signed Alpine index gzip member')
	}
	apkindex_bytes, apkindex_sha256, content := index_payload(signed_copy, include_content)!
	return IndexVerification{
		index_archive_sha256: sha256.sum(archive).hex()
		signed_member_sha256: sha256.sum(signed).hex()
		apkindex_sha256:      apkindex_sha256
		apkindex_bytes:       apkindex_bytes
		signature_algorithm:  signature.algorithm
		signing_key:          key_name
		signing_key_sha256:   key_sha256
	}, content
}
