// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import json2
import net
import networkinterfaces
import os
import time

#include <fcntl.h>
#include <sys/reboot.h>
#include <sys/syscall.h>
#include <unistd.h>

fn C.reboot(int) int
fn C.geteuid() u32
fn C.setgid(u32) int
fn C.setuid(u32) int

const console = $if arm64 { c'/dev/console' } $else { c'/dev/com1' }

fn report(fd int, line string) {
	message := line + '\n'
	C.write(fd, message.str, uint(message.len))
}

fn run(command string, args []string) os.Result {
	mut child := os.new_process(command)
	defer { child.close() }
	child.set_args(args)
	child.set_redirect_stdio()
	child.run()
	output := child.stdout_slurp() + child.stderr_slurp()
	child.wait()
	return os.Result{ exit_code: child.code, output: output }
}

fn verify_routes(name string, interfaces networkinterfaces.Inventory) !string {
	result := run('/usr/bin/vinix-admin', ['network', 'routes'])
	if result.exit_code != 0 { return error('route inventory failed. ${result.output}') }
	inventory := json2.decode[networkinterfaces.RouteInventory](result.output)!
	if inventory.version != 1 || inventory.interfaces.len != interfaces.interfaces.len {
		return error('unexpected interface route inventory. ${result.output}')
	}
	for i, link in inventory.interfaces {
		if link.index != interfaces.interfaces[i].index || link.name != interfaces.interfaces[i].name {
			return error('route inventory changed the interface identity. ${result.output}')
		}
		if name == 'configured' && link.name == 'eth0' {
			connected := networkinterfaces.Route{'ipv4', '10.0.2.0', 28, '', '10.0.2.6', 254, 2,
				253, 0}
			default := networkinterfaces.Route{'ipv4', '0.0.0.0', 0, '10.0.2.3', '', 254, 4, 0, 0}
			if link.routes.len != 2 || connected !in link.routes || default !in link.routes {
				return error('missing static connected or default route. ${result.output}')
			}
		} else if link.routes.len != 0 {
			return error('interface without published routes reports one. ${result.output}')
		}
	}
	return result.output.trim_space()
}

fn read_traffic_report(interfaces networkinterfaces.Inventory) !networkinterfaces.TrafficInventory {
	result := run('/usr/bin/vinix-admin', ['network', 'status-json'])
	if result.exit_code != 0 { return error('traffic inventory failed. ${result.output}') }
	report := json2.decode[networkinterfaces.TrafficInventory](result.output)!
	if report.version != 1 || report.interfaces.len != interfaces.interfaces.len
		|| result.output != json2.encode(report) + '\n' {
		return error('unexpected traffic inventory. ${result.output}')
	}
	for i, row in report.interfaces {
		if row.name != interfaces.interfaces[i].name {
			return error('traffic inventory changed the interface name. ${result.output}')
		}
	}
	if report.interfaces[0] != (networkinterfaces.TrafficInterface{name: 'lo'}) {
		return error('traffic inventory did not preserve the kernel loopback fields. ${result.output}')
	}
	return report
}

fn transfer_counter_probe() ! {
	mut socket := net.listen_udp('10.0.2.6:0')!
	defer { socket.close() or {} }
	socket.set_read_timeout(2 * time.second)
	peers := net.resolve_addrs('10.0.2.2:69', .ip, .udp)!
	request := '\x00\x01counter-probe\x00octet\x00'
	if socket.write_to_string(peers[0], request)! != request.len { return error('short TFTP request') }
	mut data := []u8{len: 64}
	count, peer := socket.read(mut data)!
	if data[..count].bytestr() != '\x00\x03\x00\x01vinix-counter-probe' {
		return error('unexpected counter probe response')
	}
	socket.write_to_string(peer, '\x00\x04\x00\x01')!
}

fn verify_traffic(name string, interfaces networkinterfaces.Inventory) !string {
	before := read_traffic_report(interfaces)!
	raw := run('/usr/bin/vinix-admin', ['network', 'status'])
	if raw.exit_code != 0 || !raw.output.contains('Inter-|') || !raw.output.contains('lo:')
		|| raw.output.contains('eth0:') != (name != 'loopback') {
		return error('text traffic view failed. ${raw.output}')
	}
	if name != 'configured' { return json2.encode(before) }
	transfer_counter_probe()!
	after := read_traffic_report(interfaces)!
	original := before.interfaces[1]
	current := after.interfaces[1]
	if current.receive.bytes <= original.receive.bytes || current.receive.packets <= original.receive.packets
		|| current.transmit.bytes <= original.transmit.bytes || current.transmit.packets <= original.transmit.packets {
		return error('the TFTP exchange did not advance the Ethernet receive and transmit counters')
	}
	return json2.encode(after)
}

fn wait_for_traffic_interval(mut sampler os.Process) ! {
	path := '/proc/${sampler.pid}/syscall'
	for _ in 0 .. 250 {
		if !sampler.is_alive() { break }
		active := os.read_file(path) or { '' }
		call := active.all_before(' ').int()
		if call == C.SYS_nanosleep || call == C.SYS_clock_nanosleep { return }
		time.sleep(8 * time.millisecond)
	}
	return error('network traffic sampler did not wait after the first snapshot')
}

fn traffic_delta_within[T](first T, delta T, last T) bool {
	$for field in T.fields {
		if last.$(field.name) < first.$(field.name)
			|| delta.$(field.name) > last.$(field.name) - first.$(field.name) {
			return false
		}
	}
	return true
}

fn verify_traffic_delta(name string, interfaces networkinterfaces.Inventory, single bool) !string {
	active := name == 'configured'
	seconds := if active { 4 } else { 1 }
	first_link := if single && name != 'loopback' { 1 } else { 0 }
	mut args := if name == 'loopback' { []string{} } else { ['network'] }
	prefix := if name == 'loopback' { 'network-' } else { '' }
	if single {
		args << [prefix + 'interface-traffic-delta-json', interfaces.interfaces[first_link].name]
	} else {
		args << prefix + 'traffic-delta-json'
	}
	args << seconds.str()
	before := read_traffic_report(interfaces)!
	mut sampler := os.new_process(if name == 'loopback' { '/usr/sbin/vinix-system' } else { '/usr/bin/vinix-admin' })
	defer {
		if sampler.is_alive() { sampler.signal_term(); sampler.wait() }
		sampler.close()
	}
	sampler.set_args(args)
	sampler.set_redirect_stdio()
	sampler.run()
	if active {
		wait_for_traffic_interval(mut sampler)!
		transfer_counter_probe()!
	}
	output := sampler.stdout_slurp()
	diagnostic := sampler.stderr_slurp()
	sampler.wait()
	if sampler.code != 0 { return error('network traffic sampling failed. ${diagnostic}') }
	delta := json2.decode[networkinterfaces.TrafficDelta](output, strict: true)!
	count := if single { 1 } else { interfaces.interfaces.len }
	if delta.version != 1 || delta.elapsed_ms + 10 < u64(seconds * 1000)
		|| delta.interfaces.len != count || output != json2.encode(delta) + '\n' {
		return error('invalid network traffic delta. ${output}')
	}
	after := read_traffic_report(interfaces)!
	for offset, row in delta.interfaces {
		i := first_link + offset
		link := interfaces.interfaces[i]
		if row.index != link.index || row.name != link.name
			|| !traffic_delta_within(before.interfaces[i].receive, row.receive, after.interfaces[i].receive)
			|| !traffic_delta_within(before.interfaces[i].transmit, row.transmit, after.interfaces[i].transmit) {
			return error('network traffic delta changed an identity or exceeded the surrounding counters')
		}
		if row.name == 'lo' && (row.receive != networkinterfaces.ReceiveCounters{}
			|| row.transmit != networkinterfaces.TransmitCounters{}) {
			return error('network traffic delta did not preserve the zero loopback counts')
		}
		if row.name == 'eth0' && active && (row.receive.bytes == 0 || row.receive.packets == 0
			|| row.transmit.bytes == 0 || row.transmit.packets == 0) {
			return error('network traffic delta missed the in-interval TFTP exchange')
		}
	}
	return output.trim_space()
}

fn read_snapshot_report(interfaces networkinterfaces.Inventory, routes networkinterfaces.RouteInventory) !networkinterfaces.NetworkSnapshot {
	result := run('/usr/bin/vinix-admin', ['network', 'snapshot-json'])
	if result.exit_code != 0 { return error('combined network snapshot failed. ${result.output}') }
	snapshot := json2.decode[networkinterfaces.NetworkSnapshot](result.output)!
	if snapshot.version != 1 || snapshot.interfaces.len != interfaces.interfaces.len
		|| result.output != json2.encode(snapshot) + '\n' {
		return error('unexpected combined network snapshot. ${result.output}')
	}
	// IPv6 duplicate address detection can finish while the snapshot runs.
	// Bracket it with direct reads so the snapshot can match either full link row.
	after := read_links()!
	if after.interfaces.len != snapshot.interfaces.len {
		return error('interface count changed around the combined snapshot')
	}
	for i, row in snapshot.interfaces {
		if (row.link != interfaces.interfaces[i] && row.link != after.interfaces[i])
			|| row.routes != routes.interfaces[i].routes {
			return error('combined network snapshot differs from the surrounding inventories. Link before ${json2.encode(interfaces.interfaces[i])}. Link after ${json2.encode(after.interfaces[i])}. Routes ${json2.encode(routes.interfaces[i].routes)}. Snapshot ${json2.encode(row)}.')
		}
	}
	if snapshot.interfaces[0].receive != (networkinterfaces.ReceiveCounters{})
		|| snapshot.interfaces[0].transmit != (networkinterfaces.TransmitCounters{}) {
		return error('combined network snapshot did not preserve the loopback counters')
	}
	return snapshot
}

fn traffic_snapshot_within[T](first T, sample T, last T) bool {
	$for field in T.fields {
		if sample.$(field.name) < first.$(field.name) || sample.$(field.name) > last.$(field.name) {
			return false
		}
	}
	return true
}

fn verify_selected_snapshot(interfaces networkinterfaces.Inventory, routes networkinterfaces.RouteInventory) !string {
	mut selected := []networkinterfaces.SnapshotInterface{}
	for i, link in interfaces.interfaces {
		commands := [['/usr/bin/vinix-admin', 'network', 'interface-snapshot-json', link.name],
			['/usr/sbin/vinix-system', 'network-interface-snapshot-json', link.name]]
		for command_index, argv in commands {
			before_links := read_links()!
			before := read_traffic_report(before_links)!
			result := run(argv[0], argv[1..])
			after_links := read_links()!
			after := read_traffic_report(after_links)!
			if before_links.interfaces.len != interfaces.interfaces.len
				|| after_links.interfaces.len != interfaces.interfaces.len {
				return error('test interfaces changed around the selected snapshot')
			}
			if result.exit_code != 0 { return error('selected snapshot failed. ${result.output}') }
			snapshot := json2.decode[networkinterfaces.NetworkSnapshot](result.output, strict: true)!
			if snapshot.version != 1 || snapshot.interfaces.len != 1
				|| result.output != json2.encode(snapshot) + '\n' {
				return error('selected snapshot did not return one interface in version 1 JSON')
			}
			row := snapshot.interfaces[0]
			if (row.link != before_links.interfaces[i] && row.link != after_links.interfaces[i])
				|| row.routes != routes.interfaces[i].routes
				|| !traffic_snapshot_within(before.interfaces[i].receive, row.receive, after.interfaces[i].receive)
				|| !traffic_snapshot_within(before.interfaces[i].transmit, row.transmit, after.interfaces[i].transmit) {
				return error('selected snapshot disagreed with its surrounding link, route or counter reads. ${result.output}')
			}
			if command_index == 0 { selected << row }
		}
	}
	return json2.encode(networkinterfaces.NetworkSnapshot{interfaces: selected})
}

fn read_links() !networkinterfaces.Inventory {
	result := run('/usr/bin/vinix-admin', ['network', 'interfaces'])
	if result.exit_code != 0 {
		return error('vinix-admin exited ${result.exit_code}. ${result.output}')
	}
	return json2.decode[networkinterfaces.Inventory](result.output)
}

fn visible_ipv6_address_count() !int {
	links := read_links()!
	mut count := 0
	for link in links.interfaces {
		count += link.addresses.filter(it.family == 'ipv6').len
	}
	return count
}

fn verify_network_summary(scenario string, loopback_lower_up bool) !string {
	attached := scenario != 'loopback'
	configured := scenario == 'configured'
	lo_lower_up := if loopback_lower_up { 1 } else { 0 }
	link_count := if attached { 2 } else { 1 }
	lower_up := lo_lower_up + if attached { 1 } else { 0 }
	ipv4_addresses := if configured { 2 } else { 1 }
	ipv4_defaults := if configured { 1 } else { 0 }
	// QEMU's router advertisement can add a second Ethernet IPv6 address.
	// Compare the exports with independent link reads that bracket both.
	for _ in 0 .. 3 {
		ipv6_addresses := visible_ipv6_address_count()!
		reports := [run('/usr/bin/vinix-admin', ['network', 'export-summary']),
			run('/usr/sbin/vinix-system', ['network-export-summary'])]
		if visible_ipv6_address_count()! != ipv6_addresses { continue }
		expected := '{"version":1,"interfaces":${link_count},"admin_up":${link_count},"lower_up":${lower_up},"ipv4_addresses":${ipv4_addresses},"ipv6_addresses":${ipv6_addresses},"ipv4_default_routes":${ipv4_defaults},"ipv6_default_routes":0}'
		for result in reports {
			if result.exit_code != 0 || result.output != expected + '\n' {
				return error('network summary differed from the known fixture: ${result.output}')
			}
		}
		return expected
	}
	return error('IPv6 addresses changed throughout the summary verification')
}

fn require_summary_refusal(executable string, args []string, usage string) ! {
	mut child := os.new_process(executable)
	defer { child.close() }
	child.set_args(args)
	child.set_redirect_stdio()
	child.run()
	child.wait()
	if child.code == 0 || child.stdout_slurp() != '' || !child.stderr_slurp().contains(usage) {
		return error('network summary accepted an extra argument or emitted output')
	}
}

fn read_tcp_listener_report() !networkinterfaces.TcpListenerCounts {
	admin := run('/usr/bin/vinix-admin', ['network', 'export-tcp-listeners'])
	direct := run('/usr/sbin/vinix-system', ['network-export-tcp-listeners'])
	if admin.exit_code != 0 || direct.exit_code != 0 || admin.output != direct.output {
		return error('TCP listener entry points failed or differed. ${admin.output} ${direct.output}')
	}
	counts := json2.decode[networkinterfaces.TcpListenerCounts](admin.output)!
	if counts.version != 1 || admin.output != json2.encode(counts) + '\n' {
		return error('TCP listener output includes unexpected fields. ${admin.output}')
	}
	return counts
}

fn read_tcp_listener_inventory() !networkinterfaces.TcpListenerInventory {
	admin := run('/usr/bin/vinix-admin', ['network', 'tcp-listeners-json'])
	direct := run('/usr/sbin/vinix-system', ['network-tcp-listeners-json'])
	if admin.exit_code != 0 || direct.exit_code != 0 || admin.output != direct.output {
		return error('detailed TCP listener entry points failed or differed. ${admin.output} ${direct.output}')
	}
	inventory := json2.decode[networkinterfaces.TcpListenerInventory](admin.output)!
	if inventory.version != 1 || admin.output != json2.encode(inventory) + '\n' {
		return error('detailed TCP listener output includes unexpected fields. ${admin.output}')
	}
	return inventory
}

fn sample_test_tcp_listeners(configured bool) !(networkinterfaces.TcpListenerCounts, networkinterfaces.TcpListenerInventory, []networkinterfaces.TcpListener) {
	mut loopback4 := net.listen_tcp(.ip, '127.0.0.1:0', net.ListenOptions{})!
	defer { loopback4.close() or {} }
	mut wildcard4 := net.listen_tcp(.ip, '0.0.0.0:0', net.ListenOptions{})!
	defer { wildcard4.close() or {} }
	mut loopback6 := net.listen_tcp(.ip6, '[::1]:0', net.ListenOptions{})!
	defer { loopback6.close() or {} }
	mut wildcard6 := net.listen_tcp(.ip6, '[::]:0', net.ListenOptions{})!
	defer { wildcard6.close() or {} }
	mut expected := [
		networkinterfaces.TcpListener{'ipv4', '127.0.0.1', loopback4.addr()!.port()!, 'loopback'},
		networkinterfaces.TcpListener{'ipv4', '0.0.0.0', wildcard4.addr()!.port()!, 'wildcard'},
		networkinterfaces.TcpListener{'ipv6', '::1', loopback6.addr()!.port()!, 'loopback'},
		networkinterfaces.TcpListener{'ipv6', '::', wildcard6.addr()!.port()!, 'wildcard'},
	]

	// Keep both ends of an established connection alive during the scan.
	loopback4.set_accept_timeout(2 * time.second)
	mut client := net.dial_tcp(loopback4.addr()!.str())!
	defer { client.close() or {} }
	mut accepted := loopback4.accept()!
	defer { accepted.close() or {} }
	if configured {
		mut specific := net.listen_tcp(.ip, '10.0.2.6:0', net.ListenOptions{})!
		defer { specific.close() or {} }
		expected << networkinterfaces.TcpListener{'ipv4', '10.0.2.6', specific.addr()!.port()!, 'specific'}
		return read_tcp_listener_report()!, read_tcp_listener_inventory()!, expected
	}
	return read_tcp_listener_report()!, read_tcp_listener_inventory()!, expected
}

fn verify_tcp_listeners(configured bool) !(string, string) {
	baseline := read_tcp_listener_report()!
	baseline_inventory := read_tcp_listener_inventory()!
	observed, inventory, bindings := sample_test_tcp_listeners(configured)!
	mut ipv4 := baseline.ipv4
	ipv4.loopback++
	ipv4.wildcard++
	if configured { ipv4.specific++ }
	mut ipv6 := baseline.ipv6
	ipv6.loopback++
	ipv6.wildcard++
	if observed.ipv4 != ipv4 || observed.ipv6 != ipv6 {
		return error('TCP listener counts did not match the live bindings. ${json2.encode(observed)}')
	}
	mut expected := baseline_inventory.listeners.clone()
	expected << bindings
	expected.sort_with_compare(fn (a &networkinterfaces.TcpListener, b &networkinterfaces.TcpListener) int {
		family := compare_strings(a.family, b.family)
		if family != 0 { return family }
		if a.port != b.port { return int(a.port) - int(b.port) }
		return compare_strings(a.address, b.address)
	})
	if inventory.listeners != expected {
		return error('TCP listener inventory did not match the live bindings. ${json2.encode(inventory)}')
	}
	if read_tcp_listener_report()! != baseline || read_tcp_listener_inventory()! != baseline_inventory {
		return error('closing the test listeners did not restore the initial TCP report')
	}
	require_summary_refusal('/usr/bin/vinix-admin', ['network', 'export-tcp-listeners', 'extra'],
		'usage: vinix-admin network export-tcp-listeners')!
	require_summary_refusal('/usr/sbin/vinix-system', ['network-export-tcp-listeners', 'extra'],
		'usage: vinix-system network-export-tcp-listeners')!
	require_summary_refusal('/usr/bin/vinix-admin', ['network', 'tcp-listeners-json', '22'],
		'usage: vinix-admin network tcp-listeners-json')!
	require_summary_refusal('/usr/sbin/vinix-system', ['network-tcp-listeners-json', '22'],
		'usage: vinix-system network-tcp-listeners-json')!
	return json2.encode(observed), json2.encode(inventory)
}

fn ordinary(name string) !(string, string, string, string, string, string, string, string) {
	if C.setgid(1000) != 0 || C.setuid(1000) != 0 || C.geteuid() != 1000 {
		return error('could not switch to the ordinary caller')
	}
	inventory := read_links()!
	link_json := json2.encode(inventory)
	if inventory.version != 1 || inventory.interfaces.len != if name == 'loopback' { 1 } else { 2 } {
		return error('unexpected network inventory. ${link_json}')
	}
	lo := inventory.interfaces[0]
	if lo.index != 1 || lo.name != 'lo' || lo.link_type != 772 || !lo.admin_up || lo.mtu != 65536
		|| lo.operstate != 'unknown' || lo.hardware_address != ''
		|| !lo.addresses.any(it.family == 'ipv4' && it.address == '127.0.0.1' && it.prefix == 8 && it.scope == 254)
		|| !lo.addresses.any(it.family == 'ipv6' && it.address == '::1' && it.prefix == 128 && it.scope == 254) {
		return error('missing loopback identities or addresses. ${link_json}')
	}
	if name != 'loopback' {
		eth := inventory.interfaces[1]
		if eth.index != 2 || eth.name != 'eth0' || eth.link_type != 1 || !eth.admin_up || !eth.lower_up
			|| eth.operstate != 'up' || eth.mtu != 1500 || eth.hardware_address != '52:54:00:18:14:26'
			|| !eth.addresses.any(it.family == 'ipv6' && it.address.starts_with('fe80:') && it.prefix == 64 && it.scope == 253) {
			return error('missing attached Ethernet identity or link-local address. ${link_json}')
		}
		ipv4 := eth.addresses.filter(it.family == 'ipv4')
		if name == 'configured' {
			if ipv4.len != 1 || ipv4[0].address != '10.0.2.6' || ipv4[0].prefix != 28
				|| ipv4[0].flags & 0x80 == 0 {
				return error('missing the configured IPv4 address and prefix. ${link_json}')
			}
		} else if ipv4.len != 0 {
			return error('unconfigured Ethernet reports an IPv4 address. ${link_json}')
		}
	}
	routes := verify_routes(name, inventory)!
	route_inventory := json2.decode[networkinterfaces.RouteInventory](routes)!
	before := read_snapshot_report(inventory, route_inventory)!
	traffic := verify_traffic(name, inventory)!
	after_links := read_links()!
	after_routes := json2.decode[networkinterfaces.RouteInventory](verify_routes(name, after_links)!)!
	snapshot := read_snapshot_report(after_links, after_routes)!
	if name == 'configured' {
		original := before.interfaces[1]
		current := snapshot.interfaces[1]
		if current.receive.bytes <= original.receive.bytes || current.receive.packets <= original.receive.packets
			|| current.transmit.bytes <= original.transmit.bytes || current.transmit.packets <= original.transmit.packets {
			return error('the packet exchange did not advance each direction in the combined snapshot')
		}
	}
	for verb in ['interfaces', 'routes', 'status-json', 'snapshot-json'] {
		invalid := run('/usr/bin/vinix-admin', ['network', verb, 'unexpected'])
		if invalid.exit_code == 0 || !invalid.output.contains('vinix-admin network ${verb}') {
			return error('vinix-admin accepted an extra argument. ${invalid.output}')
		}
	}
	invalid := run('/usr/sbin/vinix-system', ['network-snapshot-json', 'unexpected'])
	if invalid.exit_code == 0 || !invalid.output.contains('usage: vinix-system network-snapshot-json')
		|| invalid.output.contains('"interfaces"') {
		return error('direct snapshot with an extra argument did not refuse before collecting data')
	}
	require_summary_refusal('/usr/bin/vinix-admin', ['network', 'export-summary', 'unexpected'],
		'usage: vinix-admin network export-summary')!
	require_summary_refusal('/usr/sbin/vinix-system', ['network-export-summary', 'unexpected'],
		'usage: vinix-system network-export-summary')!
	for args in [['network-traffic-delta-json'], ['network-traffic-delta-json', '1', '/proc/net/dev'],
		['network-traffic-delta-json', '0'], ['network-traffic-delta-json', '11'],
		['network-interface-traffic-delta-json', 'lo'],
		['network-interface-traffic-delta-json', '/proc/net/dev', '1'],
		['network-interface-traffic-delta-json', 'lo', '11'],
		['network-interface-traffic-delta-json', 'not-present', '1']] {
		invalid_delta := run('/usr/sbin/vinix-system', args)
		if invalid_delta.exit_code == 0 || invalid_delta.output.contains('"interfaces"') {
			return error('direct traffic delta accepted an invalid operand')
		}
	}
	for invalid_snapshot in [run('/usr/bin/vinix-admin', ['network', 'interface-snapshot-json']),
		run('/usr/bin/vinix-admin', ['network', 'interface-snapshot-json', 'lo', 'extra']),
		run('/usr/sbin/vinix-system', ['network-interface-snapshot-json', '/proc/net/dev']),
		run('/usr/sbin/vinix-system', ['network-interface-snapshot-json', 'not-present'])] {
		if invalid_snapshot.exit_code == 0 || invalid_snapshot.output.contains('"interfaces"') {
			return error('selected snapshot accepted an invalid or missing target')
		}
	}
	return link_json, routes, traffic, json2.encode(snapshot), verify_selected_snapshot(after_links, after_routes)!,
		verify_traffic_delta(name, after_links, false)!,
		verify_traffic_delta(name, after_links, true)!, verify_network_summary(name, lo.lower_up)!
}

fn main() {
	if os.args.len == 3 && os.args[1] == '--ordinary' {
		links, routes, traffic, snapshot, link_snapshot, delta, selected, summary := ordinary(os.args[2]) or {
			eprintln(err)
			exit(1)
		}
		listeners, listener_inventory := verify_tcp_listeners(os.args[2] == 'configured') or {
			eprintln(err)
			exit(1)
		}
		println(links)
		println(routes)
		println(traffic)
		println(snapshot)
		println(link_snapshot)
		println(delta)
		println(selected)
		println(summary)
		println(listeners)
		println(listener_inventory)
		return
	}
	fd := C.open(console, C.O_WRONLY | C.O_CLOEXEC, 0)
	serial := if fd >= 0 { fd } else { 1 }
	name := (os.read_file('/etc/hwtest-scenario') or { '' }).trim_space()
	report(serial, 'HWTEST START ${name}')
	result := run('/sbin/init', ['--ordinary', name])
	lines := result.output.trim_space().split_into_lines()
	if result.exit_code != 0 || lines.len != 10 {
		report(serial, 'HWTEST FAIL ${name}. ${result.output}')
	} else {
		report(serial, 'HWTEST NETWORK uid=1000 ${lines[0]}')
		report(serial, 'HWTEST ROUTES uid=1000 ${lines[1]}')
		report(serial, 'HWTEST TRAFFIC uid=1000 ${lines[2]}')
		report(serial, 'HWTEST SNAPSHOT uid=1000 ${lines[3]}')
		report(serial, 'HWTEST INTERFACE SNAPSHOT uid=1000 ${lines[4]}')
		report(serial, 'HWTEST TRAFFIC DELTA uid=1000 ${lines[5]}')
		report(serial, 'HWTEST INTERFACE TRAFFIC DELTA uid=1000 ${lines[6]}')
		report(serial, 'HWTEST NETWORK SUMMARY uid=1000 ${lines[7]}')
		report(serial, 'HWTEST TCP LISTENERS uid=1000 ${lines[8]}')
		report(serial, 'HWTEST TCP LISTENER INVENTORY uid=1000 ${lines[9]}')
		report(serial, 'HWTEST PASS ${name}')
	}
	C.reboot(0x4321fedc)
	for { time.sleep(time.second) }
}
