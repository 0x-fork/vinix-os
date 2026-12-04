// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov

module drm

import drm.gem

struct GemPrimeResource { mut: obj &gem.GemObject = unsafe { nil } }
pub fn prime_cache_attributes(object &gem.GemObject) u64 {
	mut resource := GemPrimeResource{obj: unsafe { object }}
	return resource.mapping_attributes(unsafe { nil }, 0)
}

pub fn prime_admit(object &gem.GemObject, offset u64, length u64, flags int) bool {
	mut resource := GemPrimeResource{obj: unsafe { object }}
	mut request := MappingAdmission{flags: flags}
	return resource.admit_mapping_range(unsafe { nil }, offset, length, mut request)
}

pub fn prime_mapping_can_grow(object &gem.GemObject) bool {
	mut resource := GemPrimeResource{obj: unsafe { object }}
	return resource.mapping_can_grow()
}
