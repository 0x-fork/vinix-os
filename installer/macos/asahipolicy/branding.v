// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module asahipolicy

import crypto.sha256
import encoding.binary
import os
import stbi

const m1n1_alignment = 0x4000
const m1n1_logo_payload_magic = 'm1n1_logo_256128'
const m1n1_logo_payload_size = 4 * (256 * 256 + 128 * 128)

struct SplashSignature {
	pixel_bytes int
	digest      string
}

// The pinned installer and UEFI package contain Asahi's three built-in images.
// The Fedora v1.4.21 image read back from the Vinix M1 has two Fedora images.
const m1n1_splash_signatures = [
	SplashSignature{4 * 48 * 48 + m1n1_logo_payload_size, '8d51d7e06dbf5e2585038de8eb11e59b71775c375ed008ac477e3c5b88fef9f4'},
	SplashSignature{m1n1_logo_payload_size, '785c20149e5f4b8e3f711848e16bdadcc28eafc156877e30037db0f515123503'},
]

fn blank_m1n1_splash(mut image []u8, signatures []SplashSignature) ! {
	mut payload := 0
	for boundary := m1n1_alignment; boundary <= image.len; boundary += m1n1_alignment {
		if image[boundary - 8..boundary].bytestr() == 'STACKBOT' {
			payload = boundary
			break
		}
	}
	if payload == 0 || !image[..payload].bytestr().contains('##m1n1_ver##') {
		return error('Expected a raw m1n1 boot image')
	}
	mut logo_offset, mut logo_size := 0, 0
	for offset := m1n1_alignment; offset < payload; offset += m1n1_alignment {
		for signature in signatures {
			end := offset + signature.pixel_bytes
			if end <= payload - 8 && sha256.hexhash(image[offset..end].bytestr()) == signature.digest {
				if logo_size != 0 {
					return error('Found multiple m1n1 splash image blocks')
				}
				logo_offset, logo_size = offset, signature.pixel_bytes
			}
		}
	}
	if logo_size == 0 {
		return error('Unrecognized m1n1 splash image block')
	}
	mut custom := 0
	if image[payload..].bytestr().starts_with(m1n1_logo_payload_magic) {
		custom = payload + m1n1_logo_payload_magic.len
		if image.len - custom < m1n1_logo_payload_size {
			return error('Truncated m1n1 custom splash payload')
		}
	}
	// Keep the image size, embedded config and subsequent payload offsets intact.
	for i in logo_offset .. logo_offset + logo_size {
		image[i] = 0
	}
	if custom != 0 {
		for i in custom .. custom + m1n1_logo_payload_size {
			image[i] = 0
		}
	}
}

// The first polygon of vinix-logo.svg, centered inside the picker icon.
const vinix_v = [[45.4, 10.1], [26.3, 51.8], [6.7, 10.1], [16.8, 10.1], [26.3, 31.3], [35.9, 10.1]]

fn vinix_v_contains(x f64, y f64) bool {
	mut inside := false
	for i, point in vinix_v {
		previous := vinix_v[(i + vinix_v.len - 1) % vinix_v.len]
		if (y > point[1]) != (y > previous[1])
			&& x < point[0] + (previous[0] - point[0]) * (y - point[1]) / (previous[1] - point[1]) {
			inside = !inside
		}
	}
	return inside
}

fn picker_pixels(size int) []u8 {
	mut pixels := []u8{len: size * size * 4}
	for y in 0 .. size {
		for x in 0 .. size {
			mut badge, mut glyph := 0, 0
			for dy in 0 .. 4 {
				for dx in 0 .. 4 {
					px := (x + (dx + 0.5) / 4) / size - 0.5
					py := (y + (dy + 0.5) / 4) / size - 0.5
					if px * px + py * py < 0.45 * 0.45 {
						badge++
						if vinix_v_contains(px * 73 + 26.05, py * 73 + 30.95) {
							glyph++
						}
					}
				}
			}
			if badge == 0 {
				continue
			}
			offset := (y * size + x) * 4
			for channel, background in [0x0b, 0x13, 0x1e] {
				pixels[offset + channel] = u8(background + (255 - background) * glyph / badge)
			}
			pixels[offset + 3] = u8(255 * badge / 16)
		}
	}
	return pixels
}

fn write_picker_icon(directory string) ! {
	png_path := os.join_path(directory, 'picker.png')
	defer { os.rm(png_path) or {} }
	mut icon := 'icns\x00\x00\x00\x00'.bytes()
	for index, kind in ['icp4', 'icp5', 'ic07', 'ic08', 'ic09'] {
		size := [16, 32, 128, 256, 512][index]
		pixels := picker_pixels(size)
		stbi.stbi_write_png(png_path, size, size, 4, &pixels[0], size * 4)!
		png := os.read_bytes(png_path)!
		icon << kind.bytes()
		icon << binary.big_endian_get_u32(u32(png.len + 8))
		icon << png
	}
	binary.big_endian_put_u32(mut icon[4..8], u32(icon.len))
	os.write_file_array(os.join_path(directory, 'logo.icns'), icon)!
}

fn prepare_branding(stage1_path string, stage2_path string, output string) ! {
	mut stage1 := os.read_bytes(stage1_path)!
	mut stage2 := os.read_bytes(stage2_path)!
	blank_m1n1_splash(mut stage1, m1n1_splash_signatures) or { return error('${stage1_path}: ${err}') }
	blank_m1n1_splash(mut stage2, m1n1_splash_signatures) or { return error('${stage2_path}: ${err}') }
	os.mkdir(output)!
	write_picker_icon(output)!
	os.write_file_array(os.join_path(output, 'm1n1-stage1.bin'), stage1)!
	os.write_file_array(os.join_path(output, 'm1n1-stage2.bin'), stage2)!
}
