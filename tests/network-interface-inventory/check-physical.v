// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import json2
import networkinterfaces
import os

fn counters_between[T](before T, sample T, after T) bool {
	$for field in T.fields {
		if sample.$(field.name) < before.$(field.name) || sample.$(field.name) > after.$(field.name) {
			return false
		}
	}
	return true
}

fn verify_capture(path string, expected_digest string) !int {
	lines := os.read_file(path)!.split_into_lines()
	if lines.len != 11 || lines[0] != 'Vinix aarch64' || lines[1] != '1000'
		|| expected_digest.len != 64 || !lines[2].starts_with(expected_digest + ' ')
		|| lines[10] != 'CLEANUP OK' {
		return error('capture lacks the expected guest identity, binary digest or cleanup receipt')
	}
	links_before := json2.decode[networkinterfaces.Inventory](lines[3], strict: true)!
	routes_before := json2.decode[networkinterfaces.RouteInventory](lines[4], strict: true)!
	traffic_before := json2.decode[networkinterfaces.TrafficInventory](lines[5], strict: true)!
	snapshot := json2.decode[networkinterfaces.NetworkSnapshot](lines[6], strict: true)!
	traffic_after := json2.decode[networkinterfaces.TrafficInventory](lines[7], strict: true)!
	routes_after := json2.decode[networkinterfaces.RouteInventory](lines[8], strict: true)!
	links_after := json2.decode[networkinterfaces.Inventory](lines[9], strict: true)!
	if snapshot.version != 1 || snapshot.interfaces.len == 0
		|| links_before != links_after || routes_before != routes_after
		|| links_before.interfaces.len != snapshot.interfaces.len
		|| routes_before.interfaces.len != snapshot.interfaces.len
		|| traffic_before.interfaces.len != snapshot.interfaces.len
		|| traffic_after.interfaces.len != snapshot.interfaces.len {
		return error('the physical network topology changed during the capture')
	}
	mut before := map[string]networkinterfaces.TrafficInterface{}
	mut after := map[string]networkinterfaces.TrafficInterface{}
	for row in traffic_before.interfaces { before[row.name] = row }
	for row in traffic_after.interfaces { after[row.name] = row }
	for i, row in snapshot.interfaces {
		early := before[row.link.name] or { return error('missing counter row before capture') }
		late := after[row.link.name] or { return error('missing counter row after capture') }
		route := routes_before.interfaces[i]
		if row.link != links_before.interfaces[i] || row.link.index != route.index
			|| row.link.name != route.name || row.routes != route.routes {
			return error('physical snapshot link, address or route differs from direct inventory')
		}
		if !counters_between(early.receive, row.receive, late.receive)
			|| !counters_between(early.transmit, row.transmit, late.transmit) {
			return error('physical snapshot counters fall outside their surrounding samples')
		}
	}
	return snapshot.interfaces.len
}

fn main() {
	if os.args.len != 3 {
		eprintln('usage: check-physical CAPTURE EXPECTED_BINARY_SHA256')
		exit(2)
	}
	count := verify_capture(os.args[1], os.args[2]) or {
		eprintln(err)
		exit(1)
	}
	println('Physical snapshot matched both surrounding inventories and counter samples for ${count} interfaces as UID 1000.')
}
