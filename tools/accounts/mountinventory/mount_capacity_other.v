// SPDX-License-Identifier: GPL-2.0-or-later
module mountinventory

$if !linux {
	fn measure_mount(mount Mount) MountCapacity {
		return MountCapacity{ mount: mount, status: .unavailable }
	}
}
