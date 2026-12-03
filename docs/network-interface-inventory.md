# Network interface inventory

Run `vinix-admin network interfaces` from a local login or an authenticated SSH
session. The command works under the caller's account and reads the network
namespace visible to that account. It emits one JSON object with `version` 1
and an `interfaces` array ordered by kernel interface index.

Each entry reports the interface `index` and `name`, Linux `link_type`,
`admin_up` and `lower_up` flags, `operstate`, `mtu` in bytes, and
`hardware_address`. The hardware address is populated for Ethernet when the
kernel supplies six address bytes. An empty hardware address, zero MTU, or
`unknown` operational state indicates unavailable or unspecified metadata.
`admin_up` records administrative state. `lower_up` reports `IFF_LOWER_UP`,
which describes the lower layer for a physical link.

An interface can appear before it has an IP address. Its `addresses` array
contains the reported IPv4 and IPv6 addresses, with each entry's `family`,
numeric `address`, `prefix` length, and Linux `scope` and `flags` values.
For link-local IPv6, the enclosing interface supplies the zone. The address
flags can describe tentative or deprecated addresses. Link and address dumps
are taken in sequence. Treat the result as a point-in-time observation and
rerun the command after an interrupted dump or a change in interface identity.

Vinix currently exposes `lo` and, with a supported attached network driver,
`eth0`. The [static IPv4 workflow](managed-ipv4.md) covers configuration on
static `eth0`.

## Traffic counters by interface

Use `vinix-admin network status-json` to read one version 1 JSON object
from `/proc/net/dev` under the caller's credentials. The `interfaces`
array lists each interface by `name`, including loopback and attached
Ethernet before it has an IP address. The text view is available through
`vinix-admin network status`.

Each entry contains `receive` and `transmit` objects. Both include
`bytes`, `packets`, `errors`, `dropped`, `fifo` and `compressed`.
Receive also includes `frame` and `multicast`. Transmit also includes
`collisions` and `carrier`. These are cumulative unsigned 64-bit
numbers from the kernel snapshot. Current Vinix reports Ethernet traffic
counts and zero-valued loopback fields.

## Traffic over an interval

Run `vinix-admin network traffic-delta-json SECONDS` with a whole number
from 1 to 10. The version 1 JSON reports the measured monotonic `elapsed_ms`
and the counter increases for each interface in index order. Each row has
`index`, `name`, `receive`, and `transmit`. The counter names match the
cumulative report. An unchanged counter reports zero.

Each sample checks the kernel index, name, link type, and available hardware
address around the counter read. The same identities must appear in both
samples. A missing counter row, changed identity, or decreasing counter
causes an error before any JSON is written. The command runs under the
caller's credentials and reads the caller's network namespace.

Run `vinix-admin network interface-traffic-delta-json NAME SECONDS` to
sample just one link. The version 1 report keeps the same schema and its
`interfaces` array contains one entry. The command verifies the named
link's index, type and available hardware address before and after each
counter read and across the interval. Other links can appear or disappear
during the interval. A missing or replaced target or a decreasing target
counter causes an error before JSON output.

## Routes by interface

Run `vinix-admin network routes` for a version 1 JSON object with an
`interfaces` array. Each entry includes its `index`, `name` and `routes`
array. Links with no published routes have an empty array.

Each route reports `family`, numeric `destination`, `prefix`, `gateway`,
`preferred_source`, `table`, `protocol`, `scope` and `metric`. A default
destination has prefix zero. Missing gateways and preferred sources use
empty strings. The metric defaults to zero when the kernel omits it.
The numbers for table, protocol and scope follow the rtnetlink ABI.

The inventory covers IPv4 and IPv6 unicast destination routes with one output
interface. Source-specific routes, multipath and next-hop objects have
separate routing semantics and are omitted. The current Vinix kernel
publishes connected IPv4 routes and optional default gateways on
configured Ethernet. Use `vinix-admin network interfaces` to see both
IPv4 and IPv6 addresses.

The command compares link identities before and after reading the route
dump. If a link changes identity or a route references an unknown link,
rerun the command. Treat successful output as an observation of the
kernel's published routes.

## Combined network snapshot

Run `vinix-admin network snapshot-json` from a local login or authenticated
SSH session. It reads the caller's visible network state and emits version
1 JSON. The `interfaces` array is ordered by kernel interface index. Each
entry has a `link` object with the same fields and addresses as `interfaces`,
a `routes` array, and cumulative `receive` and `transmit` counter objects.
Links without addresses or published routes still appear in the result.

The command collects addresses, routes and counters between two link dumps.
It compares the interface indexes, names, types and available hardware
addresses and requires a matching counter row for every link. If the
snapshots disagree or an address or route refers to an unknown interface,
the command returns an error before writing JSON. These are sequential
observations. Traffic counters can advance as the command runs.

Run `vinix-admin network interface-snapshot-json NAME` to read the combined
snapshot for one named link. The same version 1 `interfaces` array contains
exactly one entry. The command verifies the target's index, name, link type,
and available hardware address before and after the reads. Addresses and
routes are associated by index, and the counter row is selected by name.

Other links can change between complete dumps. Only the target's identity
must agree across them. An interrupted or malformed dump, a missing or
ambiguous target, a changed target identity, or missing target counters
causes an error before any JSON is written. The command uses the caller's
credentials and network namespace, just as the full snapshot does.

## Export network summary counts

Run `vinix-admin network export-summary` to share a count-only network
snapshot. The version 1 JSON contains `interfaces`, the numbers of links
with `admin_up` and `lower_up`, and separate IPv4 and IPv6 counts in
`ipv4_addresses`, `ipv6_addresses`, `ipv4_default_routes` and
`ipv6_default_routes`. The default-route totals count published prefix-zero
rows covered by the route inventory. Interfaces without addresses still
contribute to the interface and link flag counts. A measured zero is `0`.

The command uses the caller's network namespace and the same validation as
`snapshot-json`. The export omits names, indexes, addresses, gateways,
hardware addresses and traffic counters. An inconsistent snapshot or extra
argument produces an error with empty standard output.

## Inspect TCP listener bindings

```sh
vinix-admin network tcp-listeners-json
```

The version 1 JSON contains a `listeners` array. Each row gives the
`family`, numeric local `address`, numeric `port`, and `binding` classification
of `wildcard`, `loopback`, or `specific`. Rows start with IPv4, then IPv6.
Within a family the command orders rows by port and then by address text.
Separate sockets on the same address and port can produce identical rows.

The command uses the caller's access to the kernel's two procfs TCP tables
and reads each table separately. It prints local listeners and omits peer
addresses, connection details, and socket inodes. An unreadable or invalid
table causes an error before any JSON is written. The direct command is
`vinix-system network-tcp-listeners-json`.

## Export TCP listener counts

```sh
vinix-admin network export-tcp-listeners
```

The version 1 JSON has `ipv4` and `ipv6` objects. In each family, `wildcard`
counts listeners bound to the unspecified address, `loopback` counts
listeners bound to loopback, and `specific` counts the remaining local
bindings. An IPv4-mapped loopback address counts as loopback in the IPv6
table. A dual-stack listener contributes one row to its published table.
Each counter includes an explicit zero when no listener matches.

The command uses the caller's access to `/proc/net/tcp` and `/proc/net/tcp6`
and reads the two tables separately. It counts only TCP listener rows and
omits addresses, ports, socket inodes, and connection details. Unreadable,
incomplete, malformed, or oversized tables cause an error before any JSON
is written. The direct command is `vinix-system network-export-tcp-listeners`.

## Verification

The production CLI fixture exercises both loopback addresses, an attached
interface with IPv6 and no IPv4, and an attached interface with a static IPv4
address. It checks empty route arrays for loopback and unconfigured links,
and validates the default and connected routes on configured Ethernet.
Every scenario invokes the installed `vinix-admin` and `vinix-system` entry
points as UID 1000. The combined snapshot is checked against the separate
link and route reports and against real traffic changes. The selected
snapshot from each entry point is checked against surrounding link and
counter reads. Native fixtures cover IPv6 route decoding, malformed attributes,
mismatched link identities and orphaned rows.

```sh
v -cc clang test tools/accounts/networkinterfaces
v -path '@vlib|@vmodules|tests/hardware-platform' run tests/network-interface-inventory/run.v \
    --arch aarch64 --kernel /path/to/vinix-aarch64 --state-dir /path/to/state/arm
v -path '@vlib|@vmodules|tests/hardware-platform' run tests/network-interface-inventory/run.v \
    --arch x86_64 --kernel /path/to/vinix-x86_64 --state-dir /path/to/state/x86
```

### QEMU qualification

Source `76ac81aa5c33c5d8a0280137e7384a8b738913c8` passed the native decoder
tests and all three guest scenarios on each architecture. QEMU 11.1.3 used
HVF with virtio-net on AArch64 and TCG with e1000 on x86-64. Each guest
qualified the identity, state and address data through the installed CLI as
UID 1000 and verified that the command rejects an extra argument.

The retained workspace `~/.local/state/vinix/section18-interface-inventory.STw6Vz`
contains the test binaries, boot media, serial traces, pinned kernels and
the exact admin dispatch source used during the run. The sibling
`section18-interface-inventory.STw6Vz.inventory.json` was recorded and
independently checked against the complete workspace. Its SHA-256 is
`a408362665d4c7080a38a94a91e98f39577d5f3123e04ab391278a19b37be92c`.

### Route inventory qualification

Revision `0aa184f39` passed the native decoder and admin dispatch tests,
plus three QEMU scenarios on each architecture. The guests invoked the
installed commands as UID 1000. Configured Ethernet reported the connected
`10.0.2.0/28` route and default gateway `10.0.2.3`. Loopback and
unconfigured Ethernet stayed visible with empty route arrays. Native
fixtures checked IPv6 decoding and excluded routes with unsupported
next-hop attributes.

The retained workspace `~/.local/state/vinix/section18-routes.TJx5hp`
contains source, binary and kernel pins, boot media and serial output.
The independently checked sibling inventory has SHA-256
`8015117b4ef091b883296db746c276a51b5ed1811c3b6988a6ca3b6d50fb302f`.

### Traffic counter qualification

Revision `a6d84be93` passed five native test files and three sanitizer
test files. The parser checks covered exact column mapping, unsigned
64-bit values, duplicate names, malformed and truncated input, and the
read size bound.

The stock inventory runner passed loopback, unconfigured Ethernet and
configured Ethernet on AArch64 HVF and x86-64 TCG using retained route
qualification kernels. UID 1000 read the JSON and text views, and the
configured TFTP exchange advanced Ethernet byte and packet counts in
both directions.

The same AArch64 system executable ran from a temporary directory on
the physical M1 over host-key-verified SSH. The guest and physical
executable hashes matched. The ordinary account's JSON counters
matched the idle fields and fell within the preceding and following
`/proc/net/dev` readings for active traffic. The temporary executable
was removed after the read.

The source patch, guest workspaces, native logs and physical SSH checks
matched `~/.local/state/vinix/section18-network-traffic-json.F27TG4.tar.gz`.
Its SHA-256 is `b69f42b41990023fa9a9cef99506dc7de3e35264811b3b4db00d91dd2197cc81`.

### Combined network snapshot qualification

Revision `211c1f556` passed five native test files in standard and
AddressSanitizer/UndefinedBehaviorSanitizer builds. The decoder tests cover
link identity changes, IPv4 address and route association, missing and
unmatched traffic rows, and the largest unsigned 64-bit counter.

Using fixture revision `790a37b2e`, the stock runner passed loopback,
unconfigured Ethernet and static IPv4 on AArch64 HVF and x86-64 TCG with
the retained traffic qualification kernels. UID 1000 invoked the packaged
command, compared its links and routes to surrounding inventory reads, and
observed packet and byte counters increase in both directions during TFTP.
The fixture uses direct link reads before and after each snapshot to account
for IPv6 duplicate address detection completing during an observation.

The physical M1 ran the identical AArch64 `vinix-system` binary over pinned
SSH as UID 1000. The two link and route inventories matched the combined
snapshot, and every counter was within the surrounding reads. The temporary
executable and its directory were removed after the run. The capture checker
verifies the UID, executable digest, snapshot fields and cleanup receipt.
[Capture checker](../tests/network-interface-inventory/check-physical.v)

The complete verified archive contains the source patches, native logs, both
final guest workspaces, pinned kernels, and physical SSH capture.
It is `~/.local/state/vinix/section18-network-snapshot.wscIWd.tar.gz`,
SHA-256 `eacc0193542abe99b7c57b00fa0ed6d9cb6d5c1b091aae947e10f35375a09f5d`.

### Network traffic interval qualification

Revision `75ced9728` passed six native test files and five files under
AddressSanitizer and UndefinedBehaviorSanitizer. The unit tests checked all
16 counter columns, the largest unsigned counter, interval validation,
link replacement, a reset in a non-byte counter, and an unchanged clock.

With kernel revision `14021c7db`, the loopback, unconfigured Ethernet and
configured Ethernet scenarios passed on AArch64 HVF and x86-64 TCG. UID 1000
ran the direct and administrative commands. After the first reading, each
configured guest transferred a file over TFTP and saw positive byte and
packet changes in both directions. All deltas fit within the surrounding
cumulative readings. The loopback fields remained zero and invalid operands
produced an error before JSON output. This qualification used QEMU guests.

The source patch, native and guest logs, pinned kernels and full guest
workspaces are in
`~/.local/state/vinix/section18-network-traffic-delta.Gauq8h/network-traffic-delta.tar.gz`.
Complete byte and metadata comparison passed. The archive SHA-256 is
`62f89669195bf68d39ea5867044fb3a05d8e26a4cf747fbaf10be8f924e8f1d0`.

### Named interface interval qualification

Revision `c3fa32fb4` passed six native test files and five files with
AddressSanitizer and UndefinedBehaviorSanitizer. The tests changed other
links within and between the two samples. They also rejected a changed
or ambiguous target and refused missing or duplicate target counter rows.

The loopback, unconfigured Ethernet and configured Ethernet scenarios
all passed as UID 1000 on AArch64 HVF and x86-64 TCG with kernel revision
`14021c7db`. The direct and administrative entrypoints returned a single
row for the requested interface. A TFTP transfer during the configured
measurement advanced byte and packet counts in each direction. Invalid
operands and an absent interface produced no JSON. The same guest runs
also passed the existing all-interface report.

The source patch, test logs, staged binaries and pinned kernels are in
`~/.local/state/vinix/section18-interface-traffic-delta.3KprXW/interface-traffic-delta.tar.gz`.
The archive and a fresh restoration matched the complete byte and metadata
inventory. The archive SHA-256 is
`7b3b18821b118ca89e6e4b68a835a330f64366c0d59f4b265437df10efba40cd`.

### Selected interface snapshot qualification

Revision `3200ba5b6` passed six native network and administrative CLI test
files and five files with AddressSanitizer and UndefinedBehaviorSanitizer.
The decoder retained the target across unrelated link and route changes.
It refused a missing, renamed, replaced or ambiguous target and missing
or duplicate target counters.

The loopback, unconfigured Ethernet and static Ethernet scenarios passed
on AArch64 HVF and x86-64 TCG with the pinned `14021c7db` kernels. UID 1000
read the selected snapshot through both installed entry points. Each
returned one link with addresses, route rows and counters matching the
surrounding inventories. Missing and invalid operands produced no JSON.
The guest administrative binary also contained a parallel diagnostics
discovery entry. The archive records that source difference.

The source patch, native logs, guest workspaces and kernel pins are in
`~/.local/state/vinix/section18-interface-snapshot.NJS5YA/interface-snapshot.tar.gz`.
The archive and a fresh restoration matched the full byte and metadata
inventory. Archive SHA-256 is
`3ffb18aa5b0d4e4c8423846cfc880233c4dc73e67dd9c0e8895e3c26e90e509c`.

### Network summary export qualification

Revision `4e38f71e5` passed eight native network and administrative CLI
test files, including six replayed with AddressSanitizer and
UndefinedBehaviorSanitizer. The summary fixture verified the exact JSON
fields, counted default routes of both families, and checked explicit
zero values.

With the pinned `14021c7db` kernels, UID 1000 ran both installed entry
points on AArch64 HVF and x86-64 TCG. The loopback, unconfigured Ethernet
and configured Ethernet scenarios compared the counts to independent link
and route inventories. The fixture brackets each observation to handle
changes to IPv6 addresses during boot. Invalid operands produced no JSON.

The source patch, test logs, staged binaries and guest workspaces are in
`~/.local/state/vinix/section18-network-summary.xYDhmc/network-summary.zdelta`.
Its SHA-256 is
`8070bcd760c027835ff462ddedb31e0680132466f1bbd50c33a8adccc6507b9f`.
The adjacent `RESTORE.md` pins the selected-interface snapshot used as the
Zstandard delta base. A fresh restoration matched the original archive
and its full byte and metadata inventory. Restored archive SHA-256 is
`26fe9972ffc0e6166eeec75d789a8c64bfd37b03ec8bf3cc22571879161d9194`.

### TCP listener export qualification

Revision `0cec52fd8` passed nine native network and administrative CLI test
files. Seven files also passed with AddressSanitizer and
UndefinedBehaviorSanitizer. The native parser tests covered IPv4-mapped IPv6
loopback, a specific IPv6 address, mixed-case state values, and malformed or
oversized inputs.

The loopback, unconfigured Ethernet, and static Ethernet scenarios passed
on AArch64 HVF and x86-64 TCG with the pinned `14021c7db` kernels. UID 1000
ran both installed entry points. The fixture opened IPv4 and IPv6 wildcard
and loopback listeners and added a specific IPv4 binding on static Ethernet.
An established connection left the listener counts unchanged. The inventory
returned to its baseline after the listeners closed. Extra operands failed
with empty standard output.

The source patch, native logs, staged guest programs, and guest workspaces
are in
`~/.local/state/vinix/section18-tcp-listener-counts.gceHSu/tcp-listener-counts.zdelta`.
Its SHA-256 is
`9136646b9e9538b74b2d9aabeaa8eeb887344b5e03582ee2e2df48e1cf77e64b`.
The adjacent `RESTORE.md` pins the selected-interface archive used as the
Zstandard delta base. Decoding the durable copy reproduced the complete
original archive and its byte and metadata inventory. Restored archive
SHA-256 is `94ff40fc30d4a97bc2c0866df7eefd4ffced740b71b2c6bb8c9bbf097f3ef093`.

### Detailed TCP listener inventory qualification

Revision `c2b556455` passed nine native network and administrative CLI test
files. Seven also passed with AddressSanitizer and UndefinedBehaviorSanitizer.
The native tests verified canonical IPv4 and IPv6 addresses, mapped loopback,
ordering by port and address, duplicate bindings, and rejection of malformed
or oversized input. The count-only export used the same parsed endpoints.

The loopback, unconfigured Ethernet, and static Ethernet scenarios passed
on AArch64 HVF and x86-64 TCG with the pinned `14021c7db` kernels. UID 1000
ran both installed commands while the test held wildcard and loopback
listeners, an established connection, and a specific IPv4 binding in the
static Ethernet scenario. It compared the complete sorted inventory to the
actual bound addresses and ports. Both detail and count reports returned
to baseline after socket closure. Extra operands produced no JSON.

The source patch, native logs, staged programs, and guest workspaces are in
`~/.local/state/vinix/section18-tcp-listener-inventory.3CCyy3/tcp-listener-inventory.tar.gz`.
The durable archive and a fresh restoration matched the full byte and
metadata inventory. Archive SHA-256 is
`0e046a49c0ac527aded4bc4456988296137947604911927db1d9bd19973224b7`.
