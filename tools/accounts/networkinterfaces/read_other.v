// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module networkinterfaces

$if !linux {
	pub fn read() !Inventory {
		return error('the network interface inventory is available on Vinix')
	}

	pub fn read_routes() !RouteInventory {
		return error('the network route inventory is available on Vinix')
	}

	fn read_link_snapshot(_ string) !NetworkSnapshot {
		return error('the network snapshot is available on Vinix')
	}

	fn read_traffic_sample(_ string) !TrafficSample {
		return error('network traffic sampling is available on Vinix')
	}
}
