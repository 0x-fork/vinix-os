// SPDX-License-Identifier: GPL-2.0-or-later
module networkinterfaces

import json2
import os

const tcp_test_header = '  sl  local_address rem_address st tx_queue rx_queue tr tm->when retrnsmt uid timeout inode\n'
const tcp4_test_any = '00000000:0000'
const tcp6_test_any = '00000000000000000000000000000000:0000'

fn tcp_test_row(index int, local string, remote string, state string) string {
	return '${index}: ${local} ${remote} ${state} 00000000:00000000 00:00000000 00000000 0 0 999\n'
}

fn test_listener_counts_distinguish_bindings_and_omit_socket_data() ! {
	ipv4 := tcp_test_header + tcp_test_row(0, '00000000:0016', tcp4_test_any, '0A') +
		tcp_test_row(1, '0100007F:2382', tcp4_test_any, '0a') +
		tcp_test_row(2, '0201017f:2382', tcp4_test_any, '0A') +
		tcp_test_row(3, '0602000A:2382', tcp4_test_any, '0a') +
		tcp_test_row(4, '0100007F:2382', '0100007F:A0B1', '01')
	ipv6 := tcp_test_header.replace('rem_address', 'remote_address') +
		tcp_test_row(0, '00000000000000000000000000000000:0016', tcp6_test_any, '0a') +
		tcp_test_row(1, '00000000000000000000000001000000:2382', tcp6_test_any, '0a') +
		tcp_test_row(2, '0000000000000000FFFF00000201017F:2382', tcp6_test_any, '0a') +
		tcp_test_row(3, 'B80D0120000000000000000023010000:2382', tcp6_test_any, '0a')
	counts := TcpListenerCounts{
		ipv4: parse_tcp_listeners(ipv4, false)!
		ipv6: parse_tcp_listeners(ipv6, true)!
	}
	assert json2.encode(counts) == '{"version":1,"ipv4":{"wildcard":1,"loopback":2,"specific":1},"ipv6":{"wildcard":1,"loopback":2,"specific":1}}'
	assert parse_tcp_listeners(tcp_test_header, true)! == TcpBindingCounts{}
}

fn test_listener_counts_refuse_malformed_and_oversized_tables() ! {
	valid := tcp_test_row(0, '0100007F:2382', tcp4_test_any, '0a')
	for invalid in ['', tcp_test_header.replace('local_address', 'other'),
		tcp_test_header + valid.trim_right('\n'), tcp_test_header + '0: short\n',
		tcp_test_header + valid.replace('0a', 'zz'), tcp_test_header + valid.replace('0100007F', '010007F'),
		tcp_test_header + valid.replace('2382', '0000'), tcp_test_header + valid.replace(tcp4_test_any, '0x000000:0000')] {
		parse_tcp_listeners(invalid, false) or { continue }
		return error('accepted a malformed TCP table')
	}
	path := os.join_path(os.vtmp_dir(), 'vinix-tcp-listener-limit-${os.getpid()}')
	defer { os.rm(path) or {} }
	os.write_file(path, ' '.repeat(tcp_table_limit + 1))!
	count_tcp_listeners(path, false) or {
		assert err.msg().ends_with('TCP socket table exceeds the size limit')
		return
	}
	return error('accepted an oversized TCP table')
}
