// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.sessioncore as desktopcore
import desktop.sessionipc
import json2
import os
import time

#include <sys/wait.h>

fn C.waitpid(i32, &i32, i32) i32

const admin_program = '/usr/bin/vinix-admin'
const service_cli_broker = '/usr/bin/vinix-session'
const service_cli_name = 'fixture.service'
const provider_name = 'fixture.provider'
const bridge_name = 'fixture.bridge'
const service_cli_worker_record = '/home/sam/service-admin-worker-owner'
const service_cli_restart_delay = 60_000

struct ServiceStatusRow {
	name string
	state string
	enabled bool
	requested bool
	pid int
}

struct ServiceStatusReport {
	version int
	services []ServiceStatusRow
}

struct ServiceLogReport {
	version         int
	service         string
	requested_lines int
	truncated       bool
	text            string
}

struct ServiceDetailRow {
	name                 string
	state                string
	last_outcome         string
	last_wait_status     ?int
	restart_budget_used  int
	restart_limit        int
	backoff_remaining_ms ?int
}

struct ServiceDetailReport {
	version  int
	services []ServiceDetailRow
}

struct ServiceDependencyRow {
	name      string @[required]
	state     string @[required]
	requested bool   @[required]
	ready     bool   @[required]
}

struct ServiceDependenciesReport {
	version            int                    @[required]
	service            string                 @[required]
	state              string                 @[required]
	requested          bool                   @[required]
	dependencies_ready bool                   @[required]
	dependencies       []ServiceDependencyRow @[required]
}

fn run(argv []string, input string) os.Result {
	mut child := os.new_process(argv[0])
	defer { child.close() }
	child.set_args(argv[1..])
	child.set_redirect_stdio()
	child.run()
	if input != '' { child.stdin_write(input) }
	output := child.stdout_slurp() + child.stderr_slurp()
	child.wait()
	return os.Result{ exit_code: child.code, output: output }
}

fn service_admin_wait(state string, configured bool, requested bool) ! {
	expected := '${service_cli_name}\t${state}\t${int(configured)}\t${int(requested)}\t'
	for _ in 0 .. 150 {
		reply := sessionipc.session_call('service.status', []) or {
			time.sleep(20 * time.millisecond)
			continue
		}
		if reply.contains(expected) { return }
		time.sleep(20 * time.millisecond)
	}
	return error('service did not enter ${state} with enabled=${configured} and requested=${requested}')
}

fn service_admin_change(verb string, name string, password string) ! {
	result := run([admin_program, 'services', verb, name], password + '\n')
	if result.exit_code != 0 || !result.output.starts_with('ok\n') {
		return error('service ${verb} failed (${result.exit_code}): ${result.output}')
	}
}

fn service_admin_cli(verb string, password string) ! {
	service_admin_change(verb, service_cli_name, password)!
}

fn service_admin_status_json(state string, configured bool, requested bool) ! {
	result := run([service_cli_broker, '--service-status-json'], '')
	if result.exit_code != 0 {
		return error('service status JSON request failed: ${result.output}')
	}
	report := json2.decode[ServiceStatusReport](result.output)!
	if report.version != 1 || report.services.len != 1 {
		return error('unexpected service status JSON schema: ${result.output}')
	}
	row := report.services[0]
	if row.name != service_cli_name || row.state != state || row.enabled != configured
		|| row.requested != requested || (state == 'running' && row.pid <= 0)
		|| (state == 'stopped' && row.pid != 0) {
		return error('unexpected service status JSON values: ${result.output}')
	}
	help := run([admin_program, 'help', 'services'], '')
	if help.exit_code != 0 { return error('could not read administrative service help') }
	if help.output.contains('services status-json') {
		alias := run([admin_program, 'services', 'status-json'], '')
		if alias.exit_code != 0 || alias.output != result.output {
			return error('administrative service status JSON differs: ${alias.output}')
		}
		println('administrative service status JSON matches the direct command')
	}
}

fn service_admin_log_report(home string) ! {
	directory := os.join_path(home, '.vinix-service-logs')
	os.mkdir_all(directory, mode: 0o700)!
	path := os.join_path(directory, service_cli_name + '.log')
	os.write_file(path, 'earlier\n' + desktopcore.service_log_omitted + 'quoted "word"\t\x1b\xff')!
	os.chmod(path, 0o600)!
	expected := desktopcore.service_log_omitted + 'quoted "word"\t\\x1b\\xff'
	direct := run([service_cli_broker, '--service-logs-json', service_cli_name, '2'], '')
	alias := run([admin_program, 'services', 'logs-json', service_cli_name, '2'], '')
	text := run([admin_program, 'services', 'logs', service_cli_name, '2'], '')
	report := json2.decode[ServiceLogReport](direct.output)!
	if direct.exit_code != 0 || alias.exit_code != 0 || alias.output != direct.output
		|| report != ServiceLogReport{1, service_cli_name, 2, false, expected}
		|| text.exit_code != 0 || text.output != expected {
		return error('service log report or legacy text did not match the requested tail')
	}
	count_command := [admin_program, 'services', 'export-log-counts', service_cli_name]
	counts := run([...count_command, '2'], '')
	counts_direct := run([service_cli_broker, '--service-export-log-counts', service_cli_name, '2'], '')
	if counts.exit_code != 0 || counts_direct.exit_code != 0 || counts.output != counts_direct.output
		|| counts.output.trim_space() != '{"version":1,"requested_lines":2,"lines":2,"truncated":false}' {
		return error('service log counts included extra fields or did not match the requested tail')
	}
	os.write_file(path, 'z'.repeat(desktopcore.service_log_bytes + 17) + '\n')!
	capped := run([admin_program, 'services', 'logs-json', service_cli_name, '1'], '')
	capped_report := json2.decode[ServiceLogReport](capped.output)!
	if capped.exit_code != 0 || !capped_report.truncated
		|| capped_report.text != 'z'.repeat(desktopcore.service_log_bytes - 1) + '\n' {
		return error('service log report did not identify its byte-limited window')
	}
	counts_capped := run([...count_command, '1'], '')
	if counts_capped.exit_code != 0
		|| counts_capped.output.trim_space() != '{"version":1,"requested_lines":1,"lines":1,"truncated":true}' {
		return error('service log counts did not identify the byte-limited window')
	}
	os.write_file(path, '')!
	counts_empty := run([...count_command, '2'], '')
	if counts_empty.exit_code != 0
		|| counts_empty.output.trim_space() != '{"version":1,"requested_lines":2,"lines":0,"truncated":false}' {
		return error('service log counts did not report the empty log')
	}
	counts_invalid := run([...count_command, '201'], '')
	if counts_invalid.exit_code != 2 || counts_invalid.output.contains('"lines"') {
		return error('service log counts accepted an out-of-range request')
	}
	invalid := run([service_cli_broker, '--service-logs-json', service_cli_name, '201'], '')
	if invalid.exit_code != 2 || invalid.output.contains('"text"') {
		return error('service log JSON accepted an out-of-range line count')
	}
	println('administrative service log JSON matched the direct command and kept its byte-limit flag separate')
	println('administrative service log counts verified privacy, emptiness, bounds and clipping')
}

fn service_admin_restart_status(home string, password string) ! {
	command := [admin_program, 'services', 'status-detail-json']
	initial := run(command, '')
	direct := run([service_cli_broker, '--service-status-detail-json'], '')
	report := json2.decode[ServiceDetailReport](initial.output)!
	if initial.exit_code != 0 || direct.exit_code != 0 || initial.output != direct.output
		|| report.version != 1 || report.services.len != 1
		|| report.services[0] != ServiceDetailRow{
			name: service_cli_name
			state: 'stopped'
			last_outcome: 'none'
			restart_limit: 1
		} || !initial.output.contains('"restart_budget_used":0') {
		return error('unexpected initial restart status: ${initial.output}')
	}
	os.write_file(home + '/.service-admin-exit', 'exit')!
	service_admin_cli('start', password)!
	service_admin_wait('backoff', false, true)!
	backoff := run(command, '')
	retry_report := json2.decode[ServiceDetailReport](backoff.output)!
	if backoff.exit_code != 0 || retry_report.version != 1 || retry_report.services.len != 1 {
		return error('unexpected retry report: ${backoff.output}')
	}
	row := retry_report.services[0]
	remaining := row.backoff_remaining_ms or { return error('missing service backoff duration') }
	wait_status := row.last_wait_status or { return error('missing reaped service wait status') }
	if row.name != service_cli_name || row.state != 'backoff' || row.last_outcome != 'wait_status'
		|| wait_status != (23 << 8) || row.restart_budget_used != 1 || row.restart_limit != 1
		|| remaining < 1 || remaining > service_cli_restart_delay {
		return error('unexpected reaped service or backoff values: ${backoff.output}')
	}
	service_admin_cli('stop', password)!
	service_admin_wait('stopped', false, false)!
	println('service restart status checked wait status, retry budget and live backoff')
}

fn service_admin_stop_broker(pid int) ! {
	if !sessionipc.session_call_ok('shutdown', []) { return error('broker rejected shutdown') }
	sessionipc.session_close_control()
	mut status := i32(0)
	if C.waitpid(i32(pid), &status, 0) != pid || status != 0 {
		return error('broker did not shut down cleanly')
	}
}

fn service_admin_wait_dependencies(ready bool) ! {
	command := [admin_program, 'services', 'dependencies-json', service_cli_name]
	state := if ready { 'running' } else { 'stopped' }
	for _ in 0 .. 150 {
		result := run(command, '')
		if result.exit_code == 0 {
			report := json2.decode[ServiceDependenciesReport](result.output, strict: true)!
			expected := ServiceDependenciesReport{1, service_cli_name, state, true, ready,
				[ServiceDependencyRow{bridge_name, state, true, ready}]}
			if report == expected {
				direct := run([service_cli_broker, '--service-dependencies-json', service_cli_name], '')
				if direct.exit_code != 0 || direct.output != result.output {
					return error('dependency alias differs from the direct command: ${direct.output}')
				}
				return
			}
		}
		time.sleep(20 * time.millisecond)
	}
	return error('consumer and direct dependency did not become ${state} with readiness ${ready}')
}

fn service_admin_graph_status() ![]ServiceStatusRow {
	result := run([admin_program, 'services', 'status-json'], '')
	if result.exit_code != 0 { return error('could not read running service graph: ${result.output}') }
	report := json2.decode[ServiceStatusReport](result.output, strict: true)!
	if report.version != 1 || report.services.len != 3 {
		return error('unexpected service graph: ${result.output}')
	}
	for i, name in [service_cli_name, bridge_name, provider_name] {
		if report.services[i].name != name || report.services[i].enabled != (i != 2) {
			return error('service graph identity or enablement changed: ${result.output}')
		}
	}
	return report.services
}

fn service_admin_dependency_status(home string, password string) ! {
	os.rm(home + '/.service-admin-exit')!
	mut graph := desktopcore.Supervisor{count: 3}
	for i, name in [service_cli_name, bridge_name, provider_name] {
		mut service := desktopcore.Service{
			name: desktopcore.text(name)!
			executable: desktopcore.text('/sbin/init')!
			argument_count: 1
			dependencies: if i == 2 { u32(0) } else { u32(1) << (i + 1) }
			enabled: i != 2
		}
		service.arguments[0].set('service-admin-worker')!
		graph.services[i] = service
	}
	graph.validate()!
	config_path := home + '/.vinix-services'
	config := graph.encode()
	desktopcore.save(config_path, config)!
	broker := sessionipc.session_start_broker_at(home, service_cli_broker) or {
		return error('could not start dependency fixture broker')
	}
	service_admin_wait_dependencies(false)!
	for name in ['unknown.service', '../unsafe'] {
		invalid := run([admin_program, 'services', 'dependencies-json', name], '')
		if invalid.exit_code != 1 || invalid.output.contains('"dependencies"') {
			return error('invalid dependency request returned data: ${invalid.output}')
		}
	}
	help := run([admin_program, 'help', 'services'], '')
	if help.exit_code != 0 || !help.output.contains('services dependencies-json NAME')
		|| !help.output.contains('services restart NAME') {
		return error('service dependencies or restart command missing from help')
	}
	service_admin_change('start', provider_name, password)!
	service_admin_wait_dependencies(true)!
	before := service_admin_graph_status()!
	invalid := run([admin_program, 'services', 'restart', provider_name], 'incorrect\n')
	if invalid.exit_code == 0 || service_admin_graph_status()! != before {
		return error('wrong password altered the running service graph')
	}
	service_admin_change('restart', provider_name, password)!
	mut restarted := false
	for _ in 0 .. 150 {
		current := service_admin_graph_status()!
		restarted = true
		for i, row in current {
			if row.state != 'running' || !row.requested || row.pid <= 0 || row.pid == before[i].pid {
				restarted = false
				break
			}
		}
		if restarted { break }
		time.sleep(20 * time.millisecond)
	}
	if !restarted || os.read_file(config_path)! != config {
		return error('restart did not replace the entire running service graph with its saved configuration intact')
	}
	println('service restart replaced the provider and its consumers with a byte-identical registry')
	service_admin_change('stop', provider_name, password)!
	service_admin_wait_dependencies(false)!
	service_admin_stop_broker(broker)!
	println('service dependencies checked a stopped transitive provider, recovery, and subsequent stop')
}

fn service_admin_as_owner(home string, uid u32, password string) ! {
	mut service := desktopcore.Service{
		name:           desktopcore.text(service_cli_name)!
		executable:     desktopcore.text('/sbin/init')!
		argument_count: 1
		enabled:        false
		restart:        .on_failure
		restart_limit:  1
		restart_delay_ms: service_cli_restart_delay
	}
	service.arguments[0].set('service-admin-worker')!
	mut supervisor := desktopcore.Supervisor{ count: 1 }
	supervisor.services[0] = service
	desktopcore.save(home + '/.vinix-services', supervisor.encode())!
	mut broker := sessionipc.session_start_broker_at(home, service_cli_broker) or {
		return error('could not start service broker as ordinary account')
	}
	defer { sessionipc.session_close_control() }
	service_admin_wait('stopped', false, false)!
	status := run([admin_program, 'services', 'status'], '')
	if status.exit_code != 0 || !status.output.contains('${service_cli_name}\tstopped\t0\t0\t0') {
		return error('service status failed: ${status.output}')
	}
	service_admin_status_json('stopped', false, false)!
	service_admin_log_report(home)!
	invalid := run([service_cli_broker, '--service-status-json', service_cli_name], '')
	if invalid.exit_code != 2 || invalid.output.contains('"services"') {
		return error('service status JSON accepted an extra operand: ${invalid.output}')
	}
	os.write_file(home + '/.service-status-ready', 'ready')!
	mut isolation_checked := false
	for _ in 0 .. 500 {
		if os.exists(home + '/.service-status-checked') {
			isolation_checked = true
			break
		}
		time.sleep(20 * time.millisecond)
	}
	if !isolation_checked { return error('the guest did not finish the status isolation check') }
	for operation in ['service.enable', 'service.authorized'] {
		params := if operation == 'service.enable' {
			['0', '1']
		} else {
			['start', service_cli_name]
		}
		denial := run([service_cli_broker, '--session-control', operation, ...params], '')
		if denial.exit_code == 0 { return error('public IPC accepted ${operation}') }
	}
	if _ := sessionipc.session_authorized_service(uid, 'start', service_cli_name) {
		return error('same-UID direct helper call managed a service')
	}
	if _ := sessionipc.session_authorized_service(uid, 'restart', service_cli_name) {
		return error('same-UID direct helper call restarted a service')
	}
	service_admin_cli('start', password)!
	service_admin_wait('running', false, true)!
	service_admin_status_json('running', false, true)!
	for _ in 0 .. 100 {
		if (os.read_file(service_cli_worker_record) or { '' }) == uid.str() { break }
		time.sleep(20 * time.millisecond)
	}
	if (os.read_file(service_cli_worker_record) or { '' }) != uid.str() {
		return error('service worker did not run as the authenticated ordinary account')
	}
	service_admin_cli('stop', password)!
	service_admin_wait('stopped', false, false)!
	service_admin_cli('enable', password)!
	service_admin_wait('running', true, true)!
	service_admin_cli('stop', password)!
	service_admin_wait('stopped', true, false)!
	service_admin_status_json('stopped', true, false)!
	service_admin_stop_broker(broker)!
	broker = sessionipc.session_start_broker_at(home, service_cli_broker) or {
		return error('could not restart service broker')
	}
	service_admin_wait('running', true, true)!
	service_admin_cli('disable', password)!
	service_admin_wait('stopped', false, false)!
	service_admin_stop_broker(broker)!
	broker = sessionipc.session_start_broker_at(home, service_cli_broker) or {
		return error('could not verify disabled service after restarting the broker')
	}
	service_admin_wait('stopped', false, false)!
	result := run([admin_program, 'services', 'start', service_cli_name], 'incorrect\n')
	if result.exit_code == 0 { return error('service start succeeded with an incorrect password') }
	service_admin_wait('stopped', false, false)!
	service_admin_restart_status(home, password)!
	service_admin_stop_broker(broker)!
	service_admin_dependency_status(home, password)!
}

fn main() {
	service_admin_as_owner(os.home_dir(), u32(C.getuid()), os.get_line().trim_space()) or {
		eprintln(err.msg())
		exit(1)
	}
}
