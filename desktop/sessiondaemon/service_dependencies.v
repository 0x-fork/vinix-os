// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module sessiondaemon

import desktop.sessioncore
import math.bits

fn session_handle_service_dependencies(mut daemon SessionDaemon, mut request SessionRequest) !string {
	name := request.message.fields[1].str()
	if !sessioncore.identifier(name) { return error('expected a service name') }
	for i in 0 .. daemon.supervisor.count {
		if daemon.supervisor.services[i].name.str() == name {
			return service_dependencies_reply(&daemon.supervisor, i)
		}
	}
	return error('unknown service')
}

fn append_dependency_row(mut writer sessioncore.Writer, service &sessioncore.Service, value int) {
	writer.add(service.name.str())
	writer.add('\t')
	writer.add(sessioncore.service_state_names[int(service.state)])
	writer.add('\t')
	writer.number(int(service.requested()))
	writer.add('\t')
	writer.number(value)
	writer.add('\n')
}

fn service_dependencies_reply(supervisor &sessioncore.Supervisor, index int) string {
	service := unsafe { &supervisor.services[index] }
	mask := service.dependencies
	ready := supervisor.ready_service_mask()
	mut writer := &sessioncore.Writer{}
	defer { unsafe { free(writer) } }
	writer.add(sessioncore.service_dependencies_header)
	append_dependency_row(mut writer, service, bits.ones_count_32(mask))
	for i in 0 .. supervisor.count {
		bit := u32(1) << i
		if mask & bit == 0 { continue }
		provider := unsafe { &supervisor.services[i] }
		append_dependency_row(mut writer, provider, int(ready & bit != 0))
	}
	return writer.finish()
}
