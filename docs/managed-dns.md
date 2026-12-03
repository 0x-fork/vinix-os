# Managed DNS resolver profiles

The default profile follows the nameservers learned from DHCP, followed by any
eligible fallback servers from the boot argument `vinix.nameservers`.
Administrators can select a static profile with one to three numeric IPv4 or
IPv6 addresses, in order. The profile changes system name lookup. Address and
route configuration follows the selected boot entry. The default entry uses
DHCP. [Managed IPv4 boot profiles](managed-ipv4.md)

## Inspect and apply

```sh
vinix-admin network dns
vinix-admin network dns-review-static 192.0.2.53,2001:db8::53
vinix-admin network dns-apply-static FINGERPRINT 192.0.2.53,2001:db8::53
vinix-admin network dns-review-dhcp
vinix-admin network dns-apply-dhcp FINGERPRINT
```

Wait for the kernel to publish the DHCP resolver at least once on the installed
system. Use the `fingerprint` from the corresponding review. Any account can
inspect and review. Apply requires administrator authorization and records the
action name, actor, and result in the authentication log.

The private system journal records one outcome for each authorized apply
attempt. `dns_static_applied` and `dns_static_apply_failed` cover static
settings, and `dns_dhcp_applied` and `dns_dhcp_apply_failed` cover switches to
DHCP. An authorized action that cannot start records a failure. The event uses
the fixed `dns-profile` component and omits the account, resolver addresses,
fingerprint, arguments and command output. Use the system journal or its
count-only export from an authorized root session.

```sh
vinix-diagnostics tail 20 --system --component dns-profile
vinix-diagnostics export --system --component dns-profile
```

A static review binds the current resolver file and the exact normalized
address list. If the current file changes, review the operation again. A DHCP
review selects the live DHCP source and displays that source's current list.
The source's addresses can change as leases change, including between review
and apply. With no fresh lease, the DHCP source retains its last published list.

The profile is a root-owned regular `/etc/resolv.conf` file. Vinix replaces
the file atomically, leaving the system resolver's existing pathname and file
permissions available to applications. A restored DHCP profile shares the
current publisher's inode, so later updates reach the normal resolver path.
On an installed, writable root, a static profile survives reboot and takes
precedence over subsequent DHCP publication. The resolver controls accept
root-owned regular files in the Vinix-generated format with mode `0644`.
Keep `/etc/resolv.conf` with machine configuration when replacing the root
volume. Clients with their own resolvers or DNS caches can refresh on their own
schedule.

### Read status and reviews as JSON

```sh
vinix-admin network dns-json
vinix-admin network dns-review-static-json 192.0.2.53,2001:db8::53
vinix-admin network dns-review-dhcp-json
```

Each command writes one version 1 JSON object. Status puts the active
resolver in `profile`. Reviews put the active and proposed resolvers in
`before` and `after`, with the approval `fingerprint` at the top level. Each
profile has a `mode` of `static` or `dhcp`, and a `nameservers` array in
resolver order. Addresses use canonical numeric form. A DHCP profile with no
servers has an empty array.

The JSON commands use the same file checks and caller permissions as the
text commands. Pass the JSON review's fingerprint to the existing
administrator apply command. For a static profile, supply the reviewed list
of servers in the same order.

## Qualification

```sh
v -path '@vlib|@vmodules|tools/accounts' test tools/accounts/networkdns
tests/accounts/run --arch aarch64 --kernel /path/to/vinix --scenario managed-dns
```

Use `--arch x86_64` with the matching kernel for x86-64. The guest checks
that DHCP preserves an existing static profile, authorization and stale-review
refusal, and restoration of the live DHCP configuration. An ordinary account
reads `/etc/resolv.conf` under the `dns` promise, then queries a loopback test
resolver through musl with `inet` and `dns`. The wire query uses `inet` because
musl binds an IPv4 UDP socket before sending the query. The guest preseeds the
static file before DHCP publication to exercise the preservation path.

Revision `7af35debc` passed the managed DNS fixture on AArch64 HVF and x86-64
TCG. Four native V test files passed, covering the resolver store, managed
hosts, CLI dispatch and named authorization actions. The guest used an
initramfs and a loopback IPv4 resolver.

The build inputs, kernels, generated C, guest workspaces and logs are in
`~/.local/state/vinix/section18-managed-dns-final`. The runner used
`--failures-only` for boot-media retention. Its verified sibling
`.inventory.json` has SHA-256
`2e33389e8334a786fe9e3d26dde127e6835bcf94985931abfc071472f695bb04`.

### Installed-root reboots

```sh
v -path '@vlib|@vmodules|tests/hardware-platform' run tests/managed-dns-reboot/run.v \
    --arch aarch64 --kernel /path/to/vinix --state-dir /path/to/empty-state
```

Use `--arch x86_64` with the matching kernel for x86-64. The controller attaches
a new sparse disk to QEMU. Vinix provisions a VJFS system on the disk and
uses it as the writable root for all three boots. The test media supplies the
kernel and boot options. A different fallback address on each boot establishes
that the DHCP publisher wrote fresh state to the installed root.

An ordinary administrator applies a reviewed static resolver and powers off.
On the second boot, the fixture checks the original static bytes and inode
after fresh DHCP publication, then applies a reviewed return to DHCP. A third
boot checks that the active resolver still shares the live DHCP source inode
and that both authorization log records survived. This fixture uses QEMU's
IPv4 DHCP server. Physical IPv6 qualification remains open.

Fixture revision `dfeda1ab0` passed on AArch64 HVF and x86-64 TCG with the
retained managed DNS kernels. Each run ended with three guest-initiated
shutdowns and the on-disk VJFS signature. All 14 V test files in the
hardware-platform host harness passed.

The complete workspaces, including both sparse system disks, are archived
under `~/.local/state/vinix/section18-managed-dns-installed-reboot`. Both
archives passed comparison against their original workspaces. The verified
sibling `.inventory.json` has SHA-256
`322a8fd8c2f51f0ac1b2183f8d8cef763fc8fe39b3ef1d5258b02dad41086a6f`.

### JSON status and review qualification

Revision `da3b69d5b` passed seven native DNS, hostname, CLI and authorization
test files. The resolver tests also passed with address and undefined-behavior
sanitizers. They checked exact version 1 output, an empty DHCP nameserver
array, canonical IPv6 formatting and matching text and JSON fingerprints.

The `managed-dns` scenario passed on AArch64 HVF and x86-64 TCG using the
retained `c69c7fb04` kernels. Both guests checked the installed commands
under root and an ordinary account. They verified nameserver ordering,
refusal of unreadable resolver data, malformed addresses and path overrides,
and help for all three JSON commands. The authorized apply actions accepted
the fingerprints from JSON, recorded the administrator in the authentication
log, and preserved stale-review refusal. The existing loopback libc query
and DHCP restoration also passed.

The archive matched the retained source patch, static account tools, kernel
pins, test logs and both guest workspaces. It is
`~/.local/state/vinix/section18-managed-dns-json.7gcVtB.tar.gz` with SHA-256
`9342713fef29fd4297026cbd0d80c1e8614af9e0485857936257b21632915c52`.

### DNS apply journal qualification

Revision `e7fc59344` passed eight native test files. The action and event
codec tests passed under AddressSanitizer and UndefinedBehaviorSanitizer.
All 21 manual-free journal cases passed with heap tracking.

The `managed-dns` scenario passed on AArch64 HVF and x86-64 TCG using the
retained `c69c7fb04` kernels and the stock staged account tools. The replay
rebuilt the test init to send an ordinary account's run request directly to
the authorization socket. The outcome inventory stayed empty through DHCP
publication, reads and reviews, a direct root command, and that denied
request. Each authorized static and DHCP attempt added one fixed outcome.
Both guests verified the authentication text records, journal access by
root alone, exact count-only export, and the loopback libc resolver query.

The verified archive contains the source patch, build and replay logs,
kernel pins, staged tools and final guest workspaces. It is
`~/.local/state/vinix/section18-dns-outcomes.HSTXzI.tar.gz` with SHA-256
`bc6f10896115f5860d1a7723e6bd8d301a59dd65a948ac79f783c9069aaf91e5`.
