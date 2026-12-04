// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import tools.development.vmtrial

struct ManagedTrialConfirmation {
	format int = 1
	ticket vmtrial.Ticket
	health InstalledHealthObservation
}

fn confirm_managed_trial(request Request, fingerprint string, state string, ready_path string,
	inventory string, host_name string) !ManagedTrialConfirmation {
	ticket := read_managed_trial(request.architecture, state)!
	target := managed_installed_target(ticket)
	health := observe_installed_health_before(request, fingerprint, target,
		ticket.previous_boot_id, ready_path, inventory, host_name, ticket.deadline_ns)!
	commit_managed_confirmation(state, ticket, health)!
	return ManagedTrialConfirmation{ ticket: ticket, health: health }
}

fn managed_installed_target(ticket vmtrial.Ticket) InstalledTarget {
	slot := ticket.candidate_slot or {
		return InstalledTarget{challenge: ticket.challenge, esp: ticket.candidate_esp}
	}
	return InstalledTarget{challenge: ticket.challenge, esp: slot.esp_guid, disk: slot.disk_guid,
		root: slot.root_guid}
}

fn read_managed_trial(architecture string, state string) !vmtrial.Ticket {
	if architecture != 'x86_64' {
		return error('managed VM trial confirmation requires x86_64')
	}
	return vmtrial.read(state)
}

fn commit_managed_confirmation(state string, ticket vmtrial.Ticket, health InstalledHealthObservation) ! {
	if update_stage_stopped() { return error('managed VM trial confirmation interrupted') }
	vmtrial.confirm(state, ticket, health.receipt.boot_id)!
}
