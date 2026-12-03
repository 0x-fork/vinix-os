// SPDX-License-Identifier: GPL-2.0-or-later
module mountinventory

$if !linux {
	fn measure_mount(mount Mount) MountCapacity {
		return MountCapacity{ mount: mount, status: .unavailable }
	}

	fn read_capacity_interval(_ string, _ int) !CapacityInterval {
		return error('filesystem capacity sampling is available on Vinix')
	}
}
