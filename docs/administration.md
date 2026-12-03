# Administer Vinix from a terminal

Run `vinix-admin help` for the administrative commands and `vinix-admin help GROUP`
for the arguments in one group. The same commands work from a local shell or a
shell opened through [OpenSSH](../README.md#incoming-ssh-connections). In an SSH
session, use `ssh -t` when a command needs an interactive password prompt.

| Group | Commands | Access |
| --- | --- | --- |
| `services` | `list`, `status`, `status-json`, `status-detail-json`, `wait-json NAME STATE SECONDS`, `dependencies-json NAME`, `logs NAME LINES`, `logs-json NAME LINES`, `export-log-counts NAME LINES`, `start NAME`, `stop NAME`, `restart NAME`, `enable NAME`, `disable NAME` | Running desktop session for the calling UID. Changes require the ordinary account's own password |
| `services` | `ssh-status`, `ssh-status-json`, `ssh-start`, `ssh-stop`, `ssh-reload`, `ssh-enable`, `ssh-disable` manage the packaged OpenSSH listener and boot startup | Administrator password or root through `vinix-authd` |
| `services` | `ssh-check` validates the packaged OpenSSH configuration and host keys | Administrator password or root through `vinix-authd` |
| `services` | `audit-status`, `audit-status-json` show the background collector's state and progress. `audit-retention-json` reports retention settings and verified log sizes. `audit-flush`, `audit-flush-json` save the current kernel security snapshot | Administrator password or root through `vinix-authd` |
| `users` | `list`, `list-json`, `list-json-after UID`, `check`, `add`, `remove`, `rename`, `password`, `lock`, `admin` | Administrator password or root through `vinix-authd` |
| `storage` | `mounts`, `mounts-json`, `mounts-capacity-json`, `capacity-json PATH`, `capacity-interval-json PATH SECONDS`, `status DEVICE`, `status-json DEVICE`, `health DEVICE`, `health-json DEVICE`, and reviewed mapping creation, growth and removal | Mount and capacity views use the caller's namespace. Device reads follow the device permissions. Applying a reviewed change requires an administrator password or root |
| `network` | `status` reads interface traffic counters. `interfaces` lists current links and addresses. `routes` groups published routes by output interface. `snapshot-json` gathers links, addresses, routes and counters in one report. `hostname NAME` changes and saves the hostname. `hosts` manages local mappings. `dns` shows the active resolver profile. The `hosts-*` and `dns-*` commands review and apply changes | Counter, interface, route, mapping and profile reads are public. Changes require an administrator password or root |
| `updates` | `status` shows the installed image and any cached release notice. `status-json` reports the release tags, channels and their comparison for scripts | Read access to the release marker and cached notice |
| `updates` | `list`, `review-upgrade`, `apply-upgrade FINGERPRINT` manage application updates | Package service read permissions. Applying a reviewed change requires an administrator password or root |
| `updates` | `trial-receipt CHALLENGE` records the release and selected file digests from a [live trial boot](system-update-review.md#verify-the-live-trial-boot) | Read access to the trial guest's RAM root |
| `policy` | `show`, `review FILE`, `apply FINGERPRINT FILE` manage application policy | Package service read permissions. Applying a reviewed change requires an administrator password or root |
| `diagnostics` | `show`, `tail N` and `follow SECONDS` read logs. `export` and `export-last N` report counts by event type. `boots` lists retained boot IDs and record counts. `retention` reports journal capacity, bytes and record counts. `boot-status` reports the current desktop boot probe outcome. `compare-boot-status` compares it with the latest retained earlier boot. `boot-status-history N` lists recent boot probe outcomes. `desktop-health` checks the caller's desktop event loop, and `desktop-health-receipt CHALLENGE` binds the check to a boot. `inspect PID`, `observe PID SECONDS`, `stack PID`, `failures` and `crashes` read process snapshots, observations, user stacks and retained failures | Own session logs and desktop health for ordinary users, system logs and boot status for root, and kernel process-inspection permissions for process reports |
| `diagnostics` | [`process-io-json PID`](system-diagnostics.md#read-per-process-io-counters) reads cumulative byte and event counters for a live process. [`process-io-delta-json PID SECONDS`](system-diagnostics.md#measure-per-process-io-over-an-interval) measures their changes over an interval | Kernel process-inspection permissions |
| `diagnostics` | [`process-page-faults-json PID` and `process-page-faults-delta-json PID SECONDS`](system-diagnostics.md#read-per-process-page-faults) report cumulative minor and major faults or their increase over an interval | Kernel process-inspection permissions |
| `diagnostics` | [`process-resident-json PID` and `process-resident-delta-json PID SECONDS`](system-diagnostics.md#read-per-process-resident-memory) report resident bytes or their signed change over an interval | Kernel process-inspection permissions |

`vinix-admin services status` shows service names, process state, PID, and both
the configured and current requests to run. Use `start NAME` or `stop NAME` to
change the current request for the lifetime of the broker. Use `enable NAME` or
`disable NAME` to apply the request now and save it for later sessions. The
supervisor starts providers before their dependents and stops dependents first.
After a successful command, the process state can take time to change. A service
with `REQUESTED` set to `1` waits for its dependencies when they are down.

Use `vinix-admin services restart NAME` to request a fresh process in the
current session and reset the service's retry budget. The broker drains live
dependents before replacing the provider, then starts the dependents that are
still requested. For a stopped service, restart requests a start. The saved
enablement stays intact. The command acknowledges the request, and
`status-json` can show when the service is running with a new PID.

`vinix-admin services status-json` emits a version 1 JSON object with a
`services` array. Each entry has a `name`, `state`, configured `enabled`
flag, current `requested` flag, and numeric `pid` (zero when no process is
running). The command reads the desktop broker for the calling UID. From SSH,
run it under the account that owns the desktop session.

`vinix-admin services status-detail-json` adds restart and exit fields to the
version 1 JSON report for the same account. `last_outcome` is `none` before a
recorded outcome, `launch_failed` when the broker could not launch the service,
or `wait_status` after reaping it. In the last case `last_wait_status` contains
the raw wait status, including zero, with the guardian's status used when its
child's status is unavailable. `restart_budget_used` is the supervisor's
current retry accounting and can reach `restart_limit + 1` when the budget is
exhausted. An `always` restart policy counts successful exits too.
`backoff_remaining_ms` appears during backoff and measures the time until the
retry deadline. Starting still depends on the current request and dependencies.

Use `vinix-admin services wait-json NAME STATE SECONDS` to observe a named
service in the caller's desktop session. The states are `stopped`,
`starting`, `running`, `stopping`, `backoff`, and `failed`. The timeout is
1 to 30 seconds and uses the host's monotonic clock. The command reads the
broker through the same service status interface as `status-json` and
waits up to 100 milliseconds between samples. Short state transitions can
pass between readings.

The version 1 JSON includes `target_state`, `matched`, `elapsed_ms`, and
the last observed `service` row. Exit status `0` means the requested
state was observed by the deadline. Status `75` reports a timeout with
`matched: false`. An in-flight broker request can finish after the
deadline. An unavailable broker, unknown service, or invalid argument
returns an error with empty standard output. From SSH, run the command
as the desktop owner. Waiting leaves the service's run request and saved
configuration intact.

`vinix-admin services dependencies-json NAME` shows one service's `state`,
current `requested` flag, and `dependencies_ready` from the caller's broker.
The version 1 JSON lists direct dependencies in registry order with their
`name`, `state`, `requested` and `ready`. A dependency is ready when it is
requested, running, has no restart pending, and every service it depends on
is ready. A running provider can therefore be unready while a transitive
prerequisite is down or preparing to restart.
With no dependencies, `dependencies_ready` is true. This flag covers
dependencies only. The selected service's request, state and retry deadline
still govern when it can start. An unknown service returns an error.

Lifecycle commands authenticate through `vinix-authd`, which records the
operation, calling account, and result in its audit log. The broker receives only
a named operation for an existing user service. The desktop remains responsible
for importing or removing service definitions.

`services list` retains the broker's `vinix-service-status` version 1 format.
After the header, each tab-delimited row contains `service`, index, hex-encoded
name, state, PID, exit status, configured enable flag and failure count. State
values 0 through 5 correspond to stopped, starting, running, stopping, backoff
and failed.

Use `vinix-admin services logs NAME LINES` to read recent standard output and
errors for a service registered in your running desktop session. Request
1 to 200 lines. The broker reads at most 16 KiB from the private service
log and marks output cropped by the byte limit. The command displays
printable ASCII, tabs and newlines directly, with other bytes shown as
`\xNN`. A stopped service can still have retained output. Read the logs
under the same account, including when connecting over SSH.

`vinix-admin services logs-json NAME LINES` returns the same private tail
as a version 1 JSON object. `service` and `requested_lines` identify the
request. `text` contains the escaped service output. `truncated` is true
when the 16 KiB byte limit reaches the beginning of the returned window
while older bytes exist. A literal `[older output omitted]` line printed
by the service remains in `text`.

Use `vinix-admin services export-log-counts NAME LINES` to share the size
of the same tail in lines. The version 1 JSON contains `requested_lines`,
`lines`, and `truncated`. Blank lines and a final line without a newline
count as lines. An empty verified log reports zero. The broker computes
the counts under the service owner's permissions and returns only the
count and clipping flag. The JSON omits the service name and log text.

Run `ssh-keygen -A` as root once to prepare host keys. Use
`vinix-admin services ssh-check` to validate the current files before
starting or reloading OpenSSH. The read-only check works with the listener
stopped or active. It uses a five-second deadline and prints a fixed result.
The authorization service records the caller and exit status. To review
checks that failed, run the following command as root.

```sh
vinix-diagnostics tail 20 --system --component sshd --kind service_check_failed
```

Use `vinix-admin services ssh-start` to start the managed listener on the addresses
and ports in `/etc/ssh/sshd_config`. Start checks the configuration and host keys
before launching and reports success after OpenSSH opens its listener sockets
and signals readiness. `ssh-status` reports whether the managed process is
running.

`vinix-admin services ssh-status-json` emits one version 1 JSON object.
`running` is true when the supervisor confirms its listener process is
running. `boot_profile_present` is true when the private saved boot profile
is present with the expected ownership, permissions and size. The two
fields describe independent observations. A stopped listener can have a
saved profile. The command uses the same audited administrator authorization
as `ssh-status`. If the profile is unsafe or the supervisor control request
fails, the command returns a diagnostic and a nonzero exit code.

`ssh-stop` stops that listener, so new connections cannot use it. OpenSSH's
per-connection processes handle established sessions. After editing the OpenSSH
configuration, run `vinix-admin services ssh-reload`. The supervisor checks the
configuration and host keys before signaling its own listener. Established
sessions continue while OpenSSH reexecutes the listener under the same PID.
The command acknowledges delivery of the signal. Check the listener status and
test a new connection after changing listening addresses or authentication rules.
To start automatically on a desktop boot, generate host keys, configure SSH,
and run `vinix-admin services ssh-enable` once. It checks the configuration
and saves `sshd_config`, its standard drop-ins and the standard host keys in
the private `/root/.vinix-ssh.json` profile. A persistent `/root` or an
installed system disk is required. At boot, the graphical manager restores
the profile and starts OpenSSH after `vinix-authd` is ready. The saved
`PasswordAuthentication` setting and host key fingerprints carry over.
Run `ssh-enable` again to save later changes. Use `ssh-disable` to remove the
saved profile and disable boot startup, and `ssh-stop` to stop the listener
in the current boot.

The saved configuration supports the packaged `sshd_config.d/*.conf` include.
Files outside the profile, such as users' `authorized_keys`, use their normal
storage. On a headless boot with a ready authentication service, root can run
`/usr/sbin/vinix-system ssh boot` to restore the saved profile and start it.

Lifecycle commands target the supervisor's own child. The daemon uses its
standard syslog facility. The supervisor records managed listener starts,
failures, exits, forced stops, and reload outcomes in the root system journal.
[OpenSSH daemon options](https://man.openbsd.org/sshd), [system diagnostics](system-diagnostics.md)

Use `vinix-admin services audit-status` to see whether the background collector
is running and compare the kernel's security event sequence with the private log.
`audit-flush` saves the latest retained events and writes an explicit gap for
sequences that rolled out of the kernel ring before collection. Both commands
print counts, the boot ID, and the log's last covered sequence. The authentication
service records the caller and outcome. [Security event collection](../tools/security-events/README.md#the-collector)

Use `vinix-admin services audit-flush-json` to flush the current kernel sample
and get a versioned receipt with the exact saved watermark, the number of
events written, and the number of overwritten sequences recorded as gaps.
[Receipt fields](../tools/security-events/README.md#json-flush-receipt)

Use `vinix-admin services audit-status-json` for a versioned JSON result from
the same read-only operation. It reports whether the collector holds its
private lock and how many sequences remain beyond the log watermark in the
current boot. [JSON fields](../tools/security-events/README.md#json-status)

Use `vinix-admin services audit-retention-json` to report the configured
retention policy and the counts and byte totals of private audit logs.
The report uses the collector's shared lock and includes managed archive
slots that still exist after a policy reduction.
[Retention report fields](../tools/security-events/README.md#json-retention-report)

`vinix-admin storage review-map DEVICE SLOT OFFSET_BYTES LENGTH_BYTES ro|rw`
shows a proposed live mapping and prints its fingerprint. Use `storage apply-map`
with the same arguments followed by that fingerprint. The action opens the disk
again, verifies its identity and geometry, and passes that same open disk to the
kernel. The authentication service records the calling account and outcome.
[Reviewed logical volume creation](storage-volumes.md#reviewed-logical-volume-creation)

Use `storage review-grow DEVICE LENGTH_BYTES` or `storage review-remove DEVICE`
for a live `/dev/mapper/vinixN` mapping. Follow the matching `storage apply-grow`
or `storage apply-remove` arguments with the review fingerprint. These named
actions also record the calling account and outcome.
[Reviewed logical volume growth and removal](storage-volumes.md#reviewed-logical-volume-growth-and-removal)

Use `storage review-map-json`, `storage review-grow-json`, or
`storage review-remove-json` with the same arguments for a version 1 JSON
review. The `fingerprint` field is accepted by the matching apply command.
[Mapping review JSON fields](storage-volumes.md#json-mapping-reviews)

`vinix-admin storage status-json DEVICE` returns one snapshot of a readable
block device's geometry, state, and cumulative I/O and error counters.
[Block status JSON fields](storage-volumes.md#block-status-json)

`vinix-admin storage health-json DEVICE` reports a health summary for a
readable SMART-capable device. It omits model, serial, firmware and disk IDs.
[Device health JSON fields and exit statuses](storage-volumes.md#device-health-json)

### Inspect the caller's mount namespace

`vinix-admin storage mounts-json` returns a version 1 JSON object with a
`mounts` array from `/proc/self/mountinfo`. Each mount reports its ID,
parent ID, device numbers, root, mount point, filesystem, source, and
per-mount options. `read_only` reflects the per-mount read-only flag.

The root, mount point, and source keep mountinfo's octal escapes. Bytes
that would otherwise make the JSON string invalid UTF-8 also use octal
escapes. Mount IDs describe the caller's current mount namespace. Use
`vinix-admin storage mounts` for the text view.

#### Mount inventory qualification

Revision `98d30b582` passed the three native test files. The parser also passed
with AddressSanitizer and UndefinedBehaviorSanitizer. The AArch64 and x86-64
QEMU guests used the packaged command paths. A fixture copied the mount
namespace, created a temporary filesystem and a read-only bind, then dropped
to UID 1000. The command preserved spaces and backslashes as octal escapes,
reported the bind's shared device and separate mount ID, and refused an
alternate proc path. The parent namespace did not see either new mount.

The physical M1 ran the same AArch64 `vinix-system` binary from a private
temporary directory over host-key-pinned SSH as UID 1000. All eight JSON
records matched the raw mount table before and after the read. The temporary
directory was removed after the check.

The source patch, binaries, native and guest logs, M1 readback and replay
commands matched the private archive
`~/.local/state/vinix/section18-mount-inventory.HVu2sb.tar.gz`.
Its SHA-256 is `7de8b1d996a96f2ba5bdc9f56ee9894f0d50379995238226016be5b0ece2b42e`.

### Read filesystem capacity

`vinix-admin storage capacity-json PATH` reports the filesystem containing an
existing path. It resolves the path under the caller's credentials in their
mount namespace. Relative paths start at the current working directory.

The version 1 JSON contains `allocation_unit_bytes`, `total_bytes`,
`free_bytes`, `available_bytes`, and `read_only`. Free bytes can include space
reserved by the filesystem. Available bytes use the kernel's count for
unprivileged allocation. A filesystem that reports zero blocks returns zero
for all three byte totals. A read-only bind reports `read_only: true` even
when the underlying filesystem is writable through another path. The report
omits the input path and device identifiers. A failed lookup or an invalid
kernel result exits with an error and leaves standard output empty.

#### Filesystem capacity qualification

Revision `fccb38d52` passed all four native mount-inventory and administrative
CLI test files. All three focused capacity cases also passed under
AddressSanitizer and UndefinedBehaviorSanitizer.

The `mounts-json` guest scenario passed in 6.5 seconds on AArch64 and 63.2
seconds on x86-64 with the pinned `14021c7db` kernels. In a copied mount
namespace, UID 1000 distinguished a writable tmpfs from a read-only bind of
that filesystem. Both guests preserved zero counters from procfs and
confirmed that only root could resolve the restricted test path. The
physical M1 SSH connection timed out before login.

The complete guest workspaces, native logs and source patch were checked
against the durable archive at
`~/.local/state/vinix/section18-storage-capacity.FY0Wu5/filesystem-capacity.tar.gz`.
Its SHA-256 is
`4ee1a70ce9ca21cd8f90ac152fed49d1c4e97e7c8793f94269ca1df8fc80c415`.

### Measure filesystem capacity over an interval

Run `vinix-admin storage capacity-interval-json PATH SECONDS` to take two
capacity readings 1 to 10 seconds apart. The version 1 JSON contains the
measured monotonic `elapsed_ms` and `before` and `after` objects with the
same fields as `capacity-json PATH`.

The command opens the path using the caller's credentials, holds the first
descriptor, and resolves the path again for the second sample. Mount ID and
device identity must match, including when a path is redirected to another
bind of the same device. An inaccessible path, an unverifiable or changed
mount, or an invalid reading yields an error before JSON output.

#### Filesystem capacity interval qualification

Revision `d974f7b5a` passed five native test files and four files under
AddressSanitizer and UndefinedBehaviorSanitizer. The `mounts-json` scenario
passed with kernel revision `14021c7db` on AArch64 HVF in 12.8 seconds and
x86-64 TCG in 34.3 seconds.

UID 1000 used the direct and administrative commands in a copied mount
namespace. Both guests saw the free counters fall on a read-only bind after
writing through its writable alias. Both preserved zero procfs block counts
and refused an inaccessible path. The fixture recreated a symbolic link
between the two readings so that it resolved to another bind of the same
device. The sampler withheld the report in both guests.

The source patch, native and guest logs, staged binaries, and pinned kernels
are in `~/.local/state/vinix/section18-capacity-interval.qTSc7H/filesystem-capacity-interval.tar.gz`.
The runner discarded successful boot images to conserve disk space. Byte and
metadata comparison passed. The archive SHA-256 is
`da9a47ed22aecc42234c94adaabbbf4ecd8d4c7cc32c386452feb039de82f6da`.

### Read capacity by mount

`vinix-admin storage mounts-capacity-json` returns a version 1 JSON object
whose `mounts` array follows the caller's mount table in its original order.
Each row contains the same `mount` metadata as `mounts-json`, a `status`, and
the `capacity` fields documented above when measured. The command samples each
mount in order under the caller's credentials. It verifies the mount ID and
device numbers on the open descriptor before using it to read capacity.

| Status | Meaning |
| --- | --- |
| `measured` | The descriptor matched the listed mount and returned valid capacity counters. |
| `different_mount` | The mount point resolved to a different mount, for example when a newer mount covers it. |
| `unavailable` | The path could not be opened, the kernel did not report a mount ID, or capacity could not be read. |

An unmeasured row omits `capacity`. If the mount table itself cannot be read,
the command exits with an error and leaves standard output empty.

#### Mount capacity inventory qualification

Revision `76567e2c3` passed five native test files. The three mount-inventory
test files also passed under AddressSanitizer and UndefinedBehaviorSanitizer.
The `mounts-json` fixture passed in 6.2 seconds on AArch64 and 40.9 seconds on
x86-64 using the pinned `14021c7db` kernels. UID 1000 matched the JSON responses
from both packaged commands to the caller's mount inventory. The test kept the
writable tmpfs and read-only bind distinct, preserved procfs zero totals, and
omitted capacity for the covered tmpfs and the mount behind a restricted path.
The physical M1's pinned SSH endpoint timed out before login.

The complete guest workspaces, native logs and source patch were checked
against `~/.local/state/vinix/section18-mount-capacity.WHD27K/mount-capacity.tar.gz`.
Its SHA-256 is
`1640cd73c70b390b0ea85193ce2e483f7cf03f83e56406906f592b0d15b43911`.

The physical M1 retry used the same AArch64 build as UID 1000 over pinned
SSH. Its eight measured rows matched both mount table snapshots taken around
the read. Root and procfs totals, allocation units and read-only flags
matched independent per-path reads. The temporary remote binary was removed.
The physical evidence archive is
`~/.local/state/vinix/section18-process-io.NnNhaI/m1-mount-capacity.tar.gz`
with SHA-256 `6f3f949ae2ccbd4e527c650d31f676dd80c406900ea031a4fbef9049b7b65fb8`.

### Read the local account inventory

`vinix-admin users list-json` returns a version 1 JSON object on standard
output. Each entry in `accounts` contains a login `name`, numeric `uid`, `role`,
password `state`, and `full_name`. The inventory covers human accounts. Roles
are `admin` and `standard`. The states are `locked`, `active` when a supported
password record is set, and `no-password`. The inventory omits password
records, home paths, and SSH enrollment.

Entries are sorted by UID. If `next_after_uid` is nonzero, use it with
`vinix-admin users list-json-after UID` for the next page. A zero cursor
marks the end, including an empty result. Each page reads the account database
under its shared lock. An edit between requests can affect subsequent pages.
Each request uses the same administrator authorization and auditing as the
text listing.

### Inspect and configure the network

`vinix-admin network interfaces` reports the current links and addresses
as JSON, including links that have yet to acquire an IPv4 address.
Use `vinix-admin network routes` to see the published routes and gateways
grouped by interface.
[Network interface inventory](network-interface-inventory.md)

`vinix-admin network status-json` reports cumulative receive and transmit
counters by interface. `vinix-admin network traffic-delta-json SECONDS`
measures how much each interface's counters change over 1 to 10 seconds.
Use `vinix-admin network interface-traffic-delta-json NAME SECONDS` to
measure one named link with the same report format.
[Traffic counter schema](network-interface-inventory.md#traffic-counters-by-interface) · [Interval report](network-interface-inventory.md#traffic-over-an-interval)

`vinix-admin network snapshot-json` gathers links, addresses, published
routes and cumulative counters for remote inspection in one JSON report.
[Combined network snapshot](network-interface-inventory.md#combined-network-snapshot)

`vinix-admin network ipv4-profile-json` reports the live static profile.
Use `ipv4-profile-review-json ADDRESS/PREFIX,GATEWAY` to obtain the current
and proposed profiles and the fingerprint for authorized application.
[Live IPv4 JSON commands](managed-ipv4.md#read-the-live-profile-and-review-as-json)

Use `vinix-admin network ipv4-profile-trial-status` or the versioned
`ipv4-profile-trial-status-json` after reconnecting to recover an active
static IPv4 trial's fingerprint and remaining seconds.
Use `vinix-admin network ipv4-profile-cancel FINGERPRINT` with that
fingerprint to restore the previous profile before the deadline. These commands
require administrator authorization and record the caller and
result in the authentication audit log.
[Managed IPv4 trial](managed-ipv4.md#try-a-live-profile-with-automatic-recovery)

Use `vinix-admin diagnostics compare-boots BEFORE_UUID AFTER_UUID` to compare
event counts in your default journal. Get the two UUIDs from
`vinix-admin diagnostics boots`.
[Compare retained boots](system-diagnostics.md#compare-retained-boots)

Use `vinix-admin diagnostics export-timeline BUCKET_MS BUCKET_COUNT` to report
counts for consecutive intervals in the current boot. Use `compare-timelines`
with two boot UUIDs followed by the same bucket settings to compare two
retained boots. Both commands use your default journal and count from boot time.
[Compare event timelines](system-diagnostics.md#compare-count-only-event-timelines)

`vinix-admin diagnostics inspect PID` prints one JSON snapshot of the process.
Use `vinix-diagnostics inspect PID --thread TID` to inspect a specific thread.
`vinix-admin diagnostics process-group-json PID` reads verified counters for
the process's resource group under the caller's inspection permissions.
`vinix-admin diagnostics process-group-placement-json PID` reads its
configured and effective CPU and memory-node lists and its controllers.
[Process group placement](system-diagnostics.md#read-a-process-groups-cpu-and-memory-node-placement)
`vinix-admin diagnostics process-group-memory-json PID` reads charged and
peak memory, swap, configured limits, and OOM policy for the verified group.
[Process group memory and swap](system-diagnostics.md#read-a-process-groups-memory-and-swap)
`vinix-admin diagnostics process-group-topology-json PID` reads descendant
counts, topology limits, subtree population, and local and effective freeze.
[Process group topology and freeze state](system-diagnostics.md#read-a-process-groups-topology-and-freeze-state)
`vinix-admin diagnostics process-group-io-limits-json PID` reads local disk
bandwidth and operation-rate limits for each device in the verified group.
[Process group I/O limits](system-diagnostics.md#read-a-process-groups-per-device-io-limits)
`vinix-admin diagnostics process-group-delta-json PID SECONDS` measures
changes in that group's CPU, task quota denials and completed disk I/O.
`vinix-admin diagnostics wait-process-group-pressure PID SECONDS` waits for
the next controller notification. `observe-process-group-pressure` takes a
PID, a duration and an update limit, then reports the observed snapshots
and their elapsed times. `observe-process-group-pressure-for` adds a resource
selector for memory, swap, CPU, I/O or task quota pressure. [Process group pressure](system-diagnostics.md#observe-pressure-for-one-resource)
`vinix-admin diagnostics observe-summary PID SECONDS` collects scheduling-state
counts and the longest run of sleeping samples at one syscall.
`vinix-admin diagnostics stack PID` prints a private user-stack sample.
Use `vinix-diagnostics stack PID --thread TID` to sample a specific thread.
`vinix-admin diagnostics process-exits-json` reports final resource counters
for recent exits visible under the caller's process-inspection permissions.
`vinix-admin diagnostics export-process-exits` reports aggregate outcomes
and resource use from those exits for sharing.
`vinix-admin diagnostics failures` lists recent signal deaths and nonzero exits.
`vinix-admin diagnostics export-failures` exports shareable counts from the
same caller-scoped exit records.
`vinix-admin diagnostics crashes` reads retained user stacks for fatal CPU faults.
`vinix-admin diagnostics export-crashes` summarizes retained crash samples by
signal using the same caller-scoped permissions.
[Process and thread diagnostics](system-diagnostics.md#inspect-a-process-or-thread)

`vinix-admin diagnostics memory-json` reports live system RAM, swap, and
kernel pressure counters under the caller's credentials.
[Live memory and swap counters](system-diagnostics.md#read-live-memory-and-swap-counters)

`vinix-admin diagnostics cpu-json SECONDS` samples system and per-CPU
utilization for 1 to 10 seconds under the caller's credentials.
[Live CPU utilization](system-diagnostics.md#sample-live-cpu-utilization)

`vinix-admin diagnostics system-io-json SECONDS` measures completed disk
and network payload bytes over 1 to 10 seconds.
[System-wide I/O measurements](system-diagnostics.md#measure-system-disk-and-network-io)

Run `vinix-admin diagnostics desktop-health` as the account that owns the
desktop session, locally or over an authenticated SSH connection. The version
1 JSON result contains a `state` field. The command exits successfully for
`responsive`, when the session broker received a desktop event-loop poll less
than five seconds ago through their private inherited connection.
`starting` covers the first five seconds before the first poll. `stalled`
means the broker is reachable and the poll deadline elapsed. `unavailable`
covers an absent, shutting down, unresponsive or older broker. These three
states exit with status 1. Output is limited to the schema version and state.

Use `vinix-admin diagnostics desktop-health-receipt CHALLENGE` as the same
account to include the current kernel boot UUID and a workstation-generated
challenge in a versioned receipt. The command reports the same four states
and exit statuses. A malformed challenge or unavailable boot UUID exits
with status 2 and prints the error to standard error.
[Verify live health on the installed slot](system-update-review.md#verify-live-health-on-the-installed-slot)

For package upgrades, read the output of `vinix-admin updates review-upgrade`,
then pass its fingerprint to `vinix-admin updates apply-upgrade`. Review a
policy document using `vinix-admin policy review /path/to/policy.json`, then
pass its fingerprint and the document to `vinix-admin policy apply`. The
package service checks the fingerprint against current state again before
committing. System image upgrades follow the release and installation workflow.
[Package administration and policy](application-distribution.md).

Account and hostname operations use named `vinix-authd` actions. The daemon
authenticates the kernel-reported caller and validates arguments. It records
the outcome of submitted actions in `/var/log/vinix/auth.log` and the kernel
security event stream. The current file and `auth.log.1` live in a private
root-owned directory and hold up to 256 KiB each. On the first write to an
oversized older log, the daemon keeps the newest complete lines that fit in
the previous file. Kernel audit
reporting continues if the log file is unavailable. `users add` and
`users password` prompt separately for the new account's password.
`users remove` preserves the home directory. Running the
CLI never grants access beyond the underlying tool. The authentication client
checks the server's root peer credentials before sending a request.
[Accounts and privilege boundaries](accounts.md), [managed host mappings](managed-hosts.md), [managed DNS profiles](managed-dns.md).

### Export authentication audit counts

Run `vinix-admin diagnostics export-auth-audit` as root or authorize it
with an administrator password. The command returns one version 1 JSON
object with `verification_records`, `password_change_records`,
`action_records`, `sudo_records`, and `other_records` counts. A sudo
operation can produce more than one record. The report omits times,
accounts, process IDs, action names, and outcome details.

The reader takes one snapshot of the two retained files under the rotation
lock. For an older oversized file it counts complete records in the newest
256 KiB. Interrupted writes are skipped, and complete older rows with an
unrecognized format count toward `other_records`. The authorization service
records access to the export after the snapshot finishes.

### Authentication audit export qualification

Revision `363136f05` passed six native test files and four authcore test
files with AddressSanitizer and UndefinedBehaviorSanitizer. The native
checks covered the two retained slots, oversized legacy input, interrupted
records and refusal of linked or public files.

The focused account `admin` scenario passed in AArch64 HVF and x86-64 TCG
guests with retained kernels. Both ran freshly built administrator, system
and daemon executables with the retained authentication client and account
tool. Both guests checked exact JSON counts, ordinary account denial,
audited administrator access, refusal of path overrides and suppression of
JSON output when a substituted log made the snapshot unsafe.

The source patch, input hashes, test logs and guest workspaces matched
`~/.local/state/vinix/section18-auth-audit-summary.xLPGXT.tar.gz`.
Its SHA-256 is `65235d688e99c9445b69cd1c201cd63f4a0955e11de881a45e5f1fd40908f803`.

### Audit retention report qualification

Revision `b31359ed8` passed five focused native test files. The collector
fixture checked empty and missing logs, exact byte totals, archives still
present after a policy reduction, and refusal of symlinks, hard links and
overly permissive files. Both AArch64 and x86-64 QEMU guests passed the full
account `audit` scenario with kernels from `14021c7db`. Both verified direct
root and audited administrator access, ordinary-account denial through the
CLI and daemon, refusal of path overrides and an archive with the wrong
owner, and unchanged bytes in every managed log after repeated reports.

The source patch, kernel inputs, native results and both full guest workspaces
matched `~/.local/state/vinix/section18-audit-retention.rXsbgb/audit-retention.tar.gz`
by content and metadata. Its SHA-256 is
`a89e5e017bd4e994a594c82b3b366df0e7d87a293679789d48bb473553df073c`.

### Audit flush receipt qualification

Revision `e97668f5b` passed the full account `audit` scenario on AArch64 HVF
and x86-64 TCG with kernels from `14021c7db`. Both guests matched the JSON
receipt to the actual rows and watermark in the saved log. A direct root
flush after overflowing the ring counted 256 new event rows and 352 sequences
recorded as lost. The password-authorized administrator flush recorded its
new events and no new gap. Both guests checked caller attribution, refusal
of ordinary users, and refusal of path overrides. The production account
stager built the collector and administrator CLI and installed the exact
shipped action for both architectures.

Five focused native test files passed. Four concurrent requests saved one
copy of the batch, an unchanged flush used the last archive when the active
log was missing, and malformed input or an unsafe directory produced no
receipt. The core tests passed with AddressSanitizer and UndefinedBehaviorSanitizer.
The event snapshot and event log fuzz targets checked 100,000 inputs each.

The complete proof matched its archive by content and metadata. The archive is
`~/.local/state/vinix/section18-audit-flush-json.m3PMab/audit-flush-json.tar.gz`.
Its SHA-256 is `698ed56f731f7ffcef38c370103943a35bc34829eb8d7c052169a76614548171`.
