// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module networkipv4

import json2

struct ProfileReport {
	address string
	prefix  int
	gateway string
}

struct ProfileStatusReport {
	version        int    = 1
	interface_name string = 'eth0' @[json: 'interface']
	index          u32
	mac            string
	profile        ProfileReport
}

struct ProfileReviewReport {
	version        int    = 1
	interface_name string = 'eth0' @[json: 'interface']
	index          u32
	mac            string
	before         ProfileReport
	after          ProfileReport
	fingerprint    string
}

fn (profile Profile) report() ProfileReport {
	return ProfileReport{dotted(profile.address), profile.prefix, dotted(profile.gateway)}
}

fn (state GatewayState) status_json() string {
	return json2.encode(ProfileStatusReport{
		index:   state.index
		mac:     state.mac[..6].hex()
		profile: state.profile().report()
	})
}

fn (state GatewayState) review_json(profile Profile) string {
	return json2.encode(ProfileReviewReport{
		index:       state.index
		mac:         state.mac[..6].hex()
		before:      state.profile().report()
		after:       profile.report()
		fingerprint: state.profile_fingerprint(profile)
	})
}
