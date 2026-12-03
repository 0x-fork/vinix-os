# System diagnostics

Vinix desktop images install `vinix-diagnostics`. The command reads the
system journal for root and the current user's session journal for ordinary
accounts. Root can select its own session journal with `--session`.

```sh
vinix-diagnostics show
vinix-admin diagnostics tail 20
vinix-diagnostics tail 20 --current-boot
vinix-diagnostics export > diagnostics.json
vinix-diagnostics show --system
vinix-diagnostics show --session
vinix-diagnostics show --system --current-boot
vinix-diagnostics export --current-boot
vinix-diagnostics follow 15 --system --current-boot
vinix-admin diagnostics follow 15
vinix-diagnostics kinds
vinix-diagnostics follow 15 --current-boot --component sshd --kind service_reload_failed
vinix-diagnostics export --system --current-boot --component sshd
```

`show` displays schema version 1 JSON Lines records, in journal order. Each
record carries an event type, component identifier, Unix time, monotonic
uptime in milliseconds, and any applicable process ID and numeric detail.
On supported kernels new records also carry `boot_id`, the UUID in
`/proc/sys/kernel/random/boot_id`. Security event and seccomp audit snapshots
print the same UUID without hyphens. The UUID stays fixed when the wall clock
changes and changes at the next kernel boot.
For a signal death, the detail is the signal number. For an unsuccessful
ordinary exit, it is the exit code. `service_exited` gives the wait status
as seen by the supervisor. A `service_started` record means that its
guardian was spawned, and a `service_stop_timeout` means that supervision
escalated from termination to killing its process group.

Use `tail N` to select the most recent matching records from the same retained
snapshot. Choose a decimal count from 1 to 256. The command applies all filters
before selecting the records, then emits them in journal order with the same
JSON Lines schema as `show`.
`vinix-admin diagnostics tail N` reads up to `N` records from the caller's
default journal. Use `vinix-diagnostics tail` for filters or explicit scope
selection under the same journal permissions.

For session services, `service_restart_scheduled` gives the backoff in
milliseconds. `service_restart_exhausted` gives the count of exits and
spawn failures that exhausted the budget. The PID is zero when the guardian
could not start.
One minute of actual running time replenishes the automatic restart budget.
An intentional stop leaves no restart event.

`vinix-session --service-status-json` reads one snapshot from the caller's
running desktop session broker. Its version `1` JSON object contains a
`services` array with `name`, `state`, `enabled`, `requested` and `pid` for each
service. `enabled` is the saved setting. `requested` is the current session's
request, including temporary overrides. A service without a tracked process
has PID zero. An empty broker returns an empty array. An unavailable broker
or an invalid response causes the command to exit with an error.

Root's `/var/log/vinix-diagnostics` records the start of desktop boot,
graphical manager startup failures and abnormal greeter/compositor exits.
The boot helper observes the console entering graphics mode. It reports
a missing first frame at 45 and 90 seconds while the console is observable
and records a probe failure if the console does not supply a mode. The
existing ARM watchdog can still request a kernel thread dump on the console.
An account's `$HOME/.vinix-diagnostics` records lifecycle events for the
services managed by its session broker and failures of applications started
by the compositor over its native application protocol or hosted X11 bridge.
The compositor also records approved screen shares and changes in viewer
control with component `screen-share`.
[Sharing activity](remote-screen-sharing.md#review-sharing-activity)

### Read a recorded boot probe outcome

Run `vinix-diagnostics boot-status` as root for the current boot. Use
`--previous-boot` for the most recently retained earlier boot, or
`--boot-id UUID` to select one known boot. The report uses one snapshot of
the retained and active system journal files. The current-boot report is
also available through `vinix-admin diagnostics boot-status`.

The version 1 JSON object reports `state` as `no_probe_records`, `started`,
`deadline_exceeded`, `probe_unavailable`, or `ready`. Its
`elapsed_seconds` is the latest outcome's whole-second reading from the start
of the probe. The field is omitted when no outcome is retained.
`deadline_misses` and `unavailable_checks` count the recorded checks, including
checks that preceded a late first frame. `start_retained` is false if the
start record is absent. A new start resets the attempt. A recorded first
frame is the final outcome for that attempt.

The report describes retained evidence. A recorded start alone gives no
current liveness information. The JSON omits the boot UUID, component
names, process identifiers and absolute timestamps.

### Compare two boot probe outcomes

Run `vinix-admin diagnostics compare-boot-status` as root to compare the
latest retained earlier boot with the running boot. The direct
`vinix-diagnostics compare-boot-status` command accepts the same default,
`--current-vs-previous`, or an explicit pair of boot UUIDs in before and
after order. Both boots must have a retained record. Automatic selection
and both outcome summaries use the same system journal snapshot.

The version 1 JSON contains the two `boot-status` reports under `before`
and `after`. When both probes recorded a first frame with a valid elapsed
time, `ready_elapsed_delta_seconds` subtracts the `before` time from the
`after` time. Negative values mean the after boot reached its first frame
sooner. The report contains the probe outcomes and counts.

### List recent boot probe outcomes

Run `vinix-admin diagnostics boot-status-history N` as root to summarize
up to 32 recent retained boots. `vinix-diagnostics boot-status-history N`
returns the same version 1 JSON. Pass a whole number from 1 to 32.

The `boots` array is ordered by each boot's last retained journal record,
newest first. Each row has a `boot_id` and its `boot-status` report under
`status`. The report uses all retained probe events for each selected
boot, including events in the rotated file. A retained boot with no probe
events has state `no_probe_records`. Untagged records are ignored, and an
empty system journal returns an empty array.

Selection and status calculation use one system journal snapshot. The
reports contain the selected boot UUIDs and probe summaries. Process IDs,
component names, and absolute timestamps are omitted.

### Export recent boot outcome counts

Run `vinix-diagnostics export-boot-status N` or
`vinix-admin diagnostics export-boot-status N` as root. Pass a whole number
from 1 to 32. The command uses the same recent-boot selection and retained
probe interpretation as `boot-status-history`, from one system journal
snapshot.

The version 1 JSON reports how many boots were selected in `boots` and one
count for each outcome in `no_probe_records`, `started`, `deadline_exceeded`,
`probe_unavailable` and `ready`. The `deadline_misses` and `unavailable_checks`
totals come from the selected boots' latest retained attempts. They include
checks before a late first frame. All counts are zero for an empty journal.

The export omits boot IDs, per-boot rows, elapsed times, and journal details.
An ordinary account or an invalid request produces an error with empty
standard output.

### Read live memory and swap counters

Run `vinix-admin diagnostics memory-json` or `vinix-diagnostics memory-json`
from a local login or an authenticated SSH session. Both commands read the
same bounded `/proc/meminfo` snapshot under the caller's credentials. They
report system-wide counters and omit host names and process details.

The version 1 JSON includes `total_bytes` and `free_bytes`. It includes
`available_bytes`, `cached_bytes`, and `slab_bytes` when the kernel reports
them. `pressure` is `normal`, `high`, or `critical` when the kernel supplies
a recognized level.

When swap counters are present, `swap` contains `total_bytes` and
`free_bytes`, including zero on a system with no configured swap. It may
also include `compressed_bytes` and `uncompressed_bytes` for pages held
in compressed RAM, and the cumulative `pageouts`, `refaults`, and
`io_errors` counters. Unavailable fields are omitted. A failed read or
invalid snapshot returns an error with empty standard output.

### Sample live CPU utilization

Run `vinix-admin diagnostics cpu-json SECONDS` or
`vinix-diagnostics cpu-json SECONDS` to measure CPU utilization over 1 to
10 seconds. The command
takes two bounded `/proc/stat` snapshots under the caller's credentials.

The version 1 JSON includes the measured monotonic `elapsed_ms`, aggregate
`busy_percent`, and a `cores` array with one row per reported logical CPU ID.
Busy time excludes idle and I/O-wait time. Each core reports its percentage
independently of the aggregate. The report omits a percentage when the
corresponding counters cannot be compared. A change in the visible CPU set
also suppresses the aggregate percentage while leaving comparable cores in
the report.

### Measure system disk and network I/O

`vinix-diagnostics system-io-json SECONDS` and `vinix-admin diagnostics
system-io-json SECONDS` sample the kernel's system-wide I/O counters over a
requested interval of 1 to 10 seconds. The version 1 report gives the actual
monotonic `elapsed_ms` and four byte deltas. `disk_read_bytes` and
`disk_write_bytes` count bytes from completed storage operations, including
background I/O. `network_received_bytes` and `network_sent_bytes` count
IPv4 and IPv6 socket payloads, including loopback. Unix sockets and protocol
overhead are outside the kernel's network counters.

An ordinary account can read the aggregate through `/proc/activity_io`.
The report contains no process, storage device, interface, or address
identifiers. A measured zero appears as `0`. Unavailable or malformed
counters and backwards readings make the command fail with empty standard
output. The samples stay outside the journal.

### Collect installed desktop readiness

After the root boot probe observes the first frame, it publishes the current
kernel boot UUID in `/run/vinix-installed-ready`. The protected, read-only stamp
lets an ordinary SSH account collect the installed-slot receipt while the
system journal stays private. The packaged init clears the previous boot's
stamp before starting desktop services because the installed runtime
directory lives on the system disk.

```sh
vinix-diagnostics installed-ready "$challenge"
```

The command uses the same measurements as the administrator's installed
readiness report. An eligible disk-only boot without a stamp returns status
75 and an empty stdout. An invalid measurement, an unsafe stamp, or a stamp
from a previous boot returns status 1. A successful command writes one JSON
receipt for the supplied challenge.

The managed OpenSSH listener reports to the system journal with component
`sshd`. The supervisor records the listener PID after it passes its startup
check. It records the wait status when the listener exits, including exits
during a status request or an administrator stop. A forced shutdown adds
`service_stop_timeout` when the supervisor sends SIGKILL. A failed start
records `service_start_failed` with zero for the PID and detail. Reload records
carry the listener PID. `service_reload_requested` means the kernel accepted
the supervisor's SIGHUP.
`service_reload_failed` has detail 1 for failed configuration or key validation
and 2 when the supervisor could not signal its listener. An explicit authorized
`vinix-admin services ssh-check` records `service_check_passed` or
`service_check_failed` with zero for the PID and detail. Startup and reload
continue to report their lifecycle outcomes. The authorization audit records
the actor and outcome. System export includes only the aggregate event counts.
[Managed OpenSSH verification](../tests/network/managed-ssh/README.md)

The IPv4 trial watchdog writes one outcome for each completed trial under
`ipv4-trial`. The fixed event kinds count confirmation, explicit cancellation,
deadline restoration, supersession and restore failure separately. The
outcome rows omit network settings and fingerprints. The same supervisor
writes a `service_exited` event with its wait status.
[Managed IPv4 trial and recovery](managed-ipv4.md#try-a-live-profile-with-automatic-recovery)

The compositor records a signal or nonzero exit when it has the child's
wait status before sending cleanup signals. A child still running after the
compositor's request write, response read or shutdown deadline produces
`application_request_timeout`, `application_response_timeout` or
`application_exit_timeout`. The record identifies the installed application
and its PID. The numeric detail is the deadline in milliseconds. A timeout
requires an expired deadline and a surviving child.
The compositor closes the affected window's channel and reaps the child,
escalating termination when the child ignores the initial signal.

The hosted X11 bridge sends the wait status of its direct application or
launcher to the desktop through a private pipe. The desktop records a crash
or nonzero exit observed before bridge shutdown, using the installed app
identifier or `hosted-package` for a signed package launch. A bridge failure
without an application report uses `x11-host`. Reports contain no package
arguments, document paths, or X11 authority data. Older bridges can still
launch apps. They provide only their own exit status. A quiet X11 surface
alone is insufficient to determine whether an application has hung.

A bridge with health reporting enabled announces a private nonblocking
request channel after startup. The desktop sends one probe at a time. The
bridge acknowledges it after an `XSync` round trip on its authenticated X
server connection. If the bridge is still alive and the reply is absent
after five seconds, the session journal records `application_response_timeout`
with component `x11-host`, the bridge PID, and `5000` as the detail. A delayed
reply permits the next probe ten seconds later. An unannounced older bridge,
normal window closure, or a vanished channel starts no new deadline.
This measures the bridge and its X server connection. A hosted application
can stall while the server continues to respond.
[Xlib output buffer and synchronization](https://xorg.freedesktop.org/archive/current/doc/libX11/libX11/libX11.html#Handling_the_Output_Buffer)

For a visible hosted window that advertises `_NET_WM_PING`, the bridge checks
for a matching reply while it continues to confirm X server progress. If the
client misses five seconds, the journal records one
`application_response_timeout` for its hosted component with PID `0` and
detail `5000`. A valid reply resumes monitoring. Window replacement, closure,
and interrupted X server progress cancel a pending deadline.
[Hosted application responsiveness](../tests/wine-host/README.md#hosted-application-responsiveness)

Each scope keeps at most two 256 KiB journal files. The directories are
mode `0700` and the files are mode `0600`, with owner and link checks on
open. Interrupted records are skipped. A read uses a bounded snapshot of
both files. The journal survives boots when its backing filesystem does.
If the directory, file, or lock is unavailable, the producer reports the
failure locally and continues.

`follow SECONDS` streams private JSON Lines records appended after the
command opens the journal. Choose a duration from 1 to 30 seconds. Each
record is flushed to standard output as it is read, including when piped
over SSH. The reader continues in journal order across rotation. If the
retention limit removes its place in the stream, the command exits with an
error on standard error. With `--include-retained`, the command first
streams matching records from the two retained files in journal order. It
then follows new records for the requested duration from that same snapshot.
The `vinix-admin` form follows the caller's default scope. Use the direct
command for replay, explicit scope selection, or boot filtering.

```sh
vinix-diagnostics follow 15 --current-boot --include-retained
```

`--current-boot` limits `show`, `tail`, `follow` and `export` to records with
the current kernel UUID and requires that UUID to be readable. Untagged records
are available in unfiltered reads.

`--kind KIND` selects one event type in `show`, `tail`, `boots`, `follow` or
`export`. Use `kinds` to list the accepted names. Those commands also accept
`--component NAME` to select an exact component identifier. Each selected
record must match every supplied filter. Journal
permissions apply before records are read. With no matches, `show`, `tail`
and `follow` emit no records, and `export` returns an empty events array.

`export` emits only a schema version and aggregate counts by event type for
matching records in the selected scope. The report omits the selected
component name, times, boot identifiers, paths, exit codes and process IDs.
Kernel messages, command arguments, environment
variables, application stdout and credentials are outside the journal schema.
Application reports come from the desktop's owned process channels.

Add `--last N` to `export` to count the newest matching retained records
in journal order. Choose 1 to 256. The command applies the scope, boot,
uptime, kind and component filters before choosing the newest records from
both retained files. The output uses the same count-only JSON schema.
`vinix-admin diagnostics export-last N` uses the caller's default journal.

```sh
vinix-diagnostics export --current-boot --component sshd --last 20
vinix-admin diagnostics export-last 20
```

## Check journal retention

```sh
vinix-admin diagnostics retention
vinix-diagnostics retention --session
```

`retention` reports the configured per-file capacity and the state of the
current and rotated journal files from one bounded snapshot. The version 1
JSON object contains `max_file_bytes`, `active`, and `previous`. Each file
entry has `present`, `bytes`, `records`, `ignored_lines`, and
`incomplete_bytes`. The report distinguishes an empty file from an absent
file. `records` counts valid events. `ignored_lines` counts complete lines
the reader cannot use. `incomplete_bytes` counts bytes after the last newline.

The report contains only capacity, file presence and counts. The admin
command uses the caller's default journal, which is the system journal for
root and the session journal for other accounts. The direct command also
accepts one explicit `--system` or `--session` scope. Selecting the system
journal requires root.

## Filter by boot and uptime

Run `vinix-diagnostics boots` to find the boot UUIDs in the caller's retained
journal. Root defaults to the system journal. Other accounts default to their
session journal. `vinix-admin diagnostics boots` uses that same default
scope. Use `vinix-diagnostics boots` to pass options. `--system` requires
root, and `--session` selects the caller's session journal.

The version 1 JSON object lists each tagged boot and its record count.
Boots appear in the order of their first matching record across the
rotated and active journal files.
Use `--kind KIND` and `--component NAME` to find boots that contain matching
events. `untagged_records` counts matching legacy records without a UUID.
An inventory with no matches has an empty `boots` array and zero untagged
records. Counts cover the same retained snapshot as `show`. The inventory
contains no per-record timestamps, component names or process IDs. Use the
count-only `export` command for a report without boot identifiers.

Use `--boot-id UUID` with `show`, `tail` or `export` to select one retained boot.
Copy the lowercase, hyphenated `boot_id` from `boots` or the private journal.
Use `--previous-boot` with the same commands to select the latest retained
boot other than the running boot. Selection uses journal order across both
files and skips untagged records. It selects the boot before applying event
filters, so a filter that finds no records returns an empty result for that
boot. If the journal has no tagged record from another boot, the command
reports the missing history and exits with status 1.
Use one boot selector per command.

With any boot selector, `show`, `tail` and `export` accept an inclusive lower bound
`--uptime-from-ms MS`, an inclusive upper bound `--uptime-to-ms MS`, or both.
The numbers match `uptime_ms` on each record. Use up to 19 decimal digits
for a value between `0` and `9223372036854775807`. The lower bound must be
at most the upper bound. Equal bounds select records with that exact uptime.
The other journal filters and scope permissions still apply. Export returns
counts by event type for the selected interval.

```sh
vinix-admin diagnostics boots
vinix-diagnostics boots --system --kind service_reload_failed --component sshd
vinix-diagnostics show --system --current-boot --uptime-to-ms 90000
vinix-diagnostics tail 20 --system --previous-boot --component sshd
vinix-diagnostics show --system --boot-id "$previous_boot_id"
vinix-diagnostics export --boot-id "$previous_boot_id" --kind process_crash \
    --uptime-from-ms 60000 --uptime-to-ms 120000
```

### Compare retained boots

Copy two distinct boot UUIDs from `vinix-diagnostics boots` and pass them
in before and after order. Both boots must be retained in the same journal.
Root defaults to the system journal. Other users default to their private
session journal. `--system` requires root, and `--session` explicitly selects
the caller's session journal.

```sh
vinix-diagnostics compare-boots "$before_boot_id" "$after_boot_id" \
    --kind service_restart_exhausted --component sshd --uptime-to-ms 120000
```

Use `--current-vs-previous` in place of the two UUIDs to put the most recent
retained boot other than the running boot in `before` and the running boot in
`after`. The previous boot follows journal order and skips untagged records.
The command selects both boots and counts their events from the same snapshot
of the rotated and active journals. It selects the boots before applying kind,
component and uptime filters.

```sh
vinix-diagnostics compare-boots --current-vs-previous --uptime-to-ms 120000
```

Use either or both of `--uptime-from-ms` and `--uptime-to-ms` to select the
same elapsed interval in each boot. Bounds are inclusive milliseconds since
boot. To compare all retained events in the caller's default journal, use
`vinix-admin diagnostics compare-boots BEFORE_UUID AFTER_UUID`.

The command counts matching records in one snapshot of the rotated and active
journal files. The version 1 JSON report lists each matching event kind with
`before` and `after` counts and a signed `delta` equal to `after` minus
`before`. A kind with no matches in either boot is omitted. When both boots
are retained but no records match the filters, `events` is empty. If either
boot is absent, the command names its position and exits with status 1. The
report omits boot UUIDs, component names, timestamps and process details.

### Export a count-only event timeline

Use `export-timeline BUCKET_MS BUCKET_COUNT` to see when matching events
cluster during one boot. Choose a bucket width of at least 1000 milliseconds
and 1 to 128 buckets. The first begins at boot unless you set
`--uptime-from-ms`. Each bucket includes its start and excludes the next
bucket's start.

```sh
vinix-diagnostics export-timeline 60000 10 --kind service_start_failed
vinix-diagnostics export-timeline 5000 12 --previous-boot --uptime-from-ms 120000
```

The command defaults to the current boot. Use `--previous-boot` or
`--boot-id UUID` for retained boots. It takes the same scope, event kind,
and component filters as `export`. The version 1 JSON contains
`uptime_from_ms`, `bucket_ms`, and `buckets` in elapsed-time order. Each
bucket is an array of event kinds and counts. A bucket with no matches is
an empty array. The report omits boot and component identifiers, individual
event times, process IDs, and numeric event details.

### Compare count-only event timelines

Use `compare-timelines BEFORE_UUID AFTER_UUID BUCKET_MS BUCKET_COUNT` to
compare the same elapsed intervals across two retained boots in one journal
snapshot. To compare the most recently retained boot other than the running
boot with the running boot, replace the UUIDs with `--current-vs-previous`.
Select the scope, kind, component and starting uptime as with `export-timeline`.

```sh
vinix-diagnostics compare-timelines --current-vs-previous 10000 12 \
    --kind service_start_failed --component sshd
```

Version 1 reports `uptime_from_ms`, `bucket_ms`, and `buckets`. Each bucket
contains `kind`, `before`, `after`, and signed `delta` for kinds present in either
boot during that interval. `delta` is the after count minus the before count.
Each bucket includes its lower bound and excludes its upper bound. Both boots
must be retained, even when the filters leave every bucket empty. The report
omits boot and component identifiers, individual timestamps, and process details.

`vinix-admin diagnostics export-timeline BUCKET_MS BUCKET_COUNT` exports the
current boot's timeline from the caller's default journal starting at boot.
`vinix-admin diagnostics compare-timelines BEFORE_UUID AFTER_UUID BUCKET_MS BUCKET_COUNT`
compares two selected boots in the same default journal, starting at boot.

## Inspect a process or thread

Use `inspect` for a single observation of a native, hosted or unsupervised
process. Select the process leader by default or supply one of its thread IDs.

```sh
vinix-diagnostics inspect 2471
vinix-diagnostics inspect 2471 --thread 2476
```

The command prints a version 1 JSON object with `pid`, `tid`, `threads` and
the sampled scheduling `state`. `syscall_number` gives the architecture's
call number when a stable in-flight sample is available.
The state and the syscall are sampled separately. A sleeping task can have
no published syscall, and a sleeping state alone is normal for much software.

The command uses the kernel's existing process-inspection credentials,
namespace, mandatory access and dumpability checks. It keeps the selected
task's syscall descriptor open across collection. The kernel rejects a
sample if the task exits, exec replaces it or its number is reused. Inspect
prints only the listed fields and erases the temporary raw read buffers. Its
output stays separate from the diagnostic journals and aggregate exports.
[Process inspection on Vinix](../tests/process-inspection/README.md#blocked-syscall-snapshots)

### List the threads of one live process

```sh
vinix-admin diagnostics process-threads-json PID
vinix-diagnostics process-threads-json PID
```

The version 1 JSON object contains the selected `pid` and a `threads` array
ordered by numeric `tid`. Each thread has a scheduling `state` and a
`syscall_number` when the kernel has a live syscall sample. Use its `tid`
with `inspect`, `observe`, or `stack` to investigate further. The inventory
omits syscall arguments, stack addresses, and command names.

The command checks the caller's process-inspection permissions and the
selected process identity. It reads the member list before and after sampling
up to 128 threads. Detected membership changes, a failed permission or
identity check, or a process exceeding the limit return an error with empty
standard output. Thread states describe successive samples from one process.

### Read per-process user and system CPU time

```sh
vinix-diagnostics process-cpu-json PID
vinix-diagnostics process-cpu-delta-json PID SECONDS
```

Both commands are also available through `vinix-admin diagnostics` under the
caller's process-inspection permissions. The version 1 JSON report includes
`pid`, `user_ns` and `system_ns`. The counters cover all threads of the process,
including exited threads, with 10 ms resolution. Child processes are accounted
for separately.

The interval command measures the increase in each counter over a requested 1
to 10 seconds and includes the actual monotonic `elapsed_ms`. An idle sample
reports zeroes. Both commands return an error with empty standard output if
the process exits or the caller loses access. An interval also requires the
same process identity and nondecreasing counters. The commands leave these
samples outside the journal.

#### Process CPU diagnostics qualification

Revision `26784668a` passed all 19 native diagnostics and admin CLI test
files. The three focused files passed with AddressSanitizer and
UndefinedBehaviorSanitizer, and the standalone CLI listed both commands.

Pinned `14021c7db` kernels passed the packaged `process-diagnostics` fixture
in 33.3 seconds on AArch64 HVF and 60.2 seconds on x86-64 TCG. Both guests
matched the split and interval counters to `/proc/PID/stat` for a UID 1000
worker. They checked a blocked zero interval, same-user admin access,
foreign-user refusal, exit, mid-interval access revocation, and procfs
substitution. The first x86-64 run finished the workload but missed its
serial marker. The replay printed that marker from the parent only after
the ordinary-account checks succeeded.

The complete evidence inventory matched a fresh extraction of
`~/.local/state/vinix/section18-process-cpu.G6DX2Y/process-cpu.tar.gz`.
The archive SHA-256 is
`ab495a1d8f2b17f5e6b225805ae775c203f9d4f75b322a6e0ca1fef306f63a77`.

### Read per-process resident memory

```sh
vinix-diagnostics process-resident-json PID
vinix-diagnostics process-resident-delta-json PID SECONDS
```

Both commands are also available through `vinix-admin diagnostics` under the
caller's process-inspection permissions. The version 1 snapshot reports `pid`
and `resident_bytes` from the resident page count in `/proc/PID/stat` and
the running system's page size. The count describes the process address space,
including resident shared pages.

The interval command samples the same live process twice over a requested 1
to 10 seconds. It reports `resident_bytes_before`, `resident_bytes_after`,
signed `resident_bytes_delta` and actual monotonic `elapsed_ms`. A negative
delta indicates that residency fell between samples. Exit, identity changes,
loss of inspection access and unavailable residency return an error with
empty standard output. The samples stay outside the journal.

#### Process resident memory qualification

Revision `8e9f9427f` passed all 20 native diagnostics and administrative CLI
test files with both default and manual memory management. The focused
resident-memory and CLI tests also passed AddressSanitizer and
UndefinedBehaviorSanitizer with manual memory management. Activity Monitor
uses the same procfs parser and passed 116 integration and 16 heap and
lifetime checks.

The packaged `process-diagnostics` scenario passed with pinned `14021c7db`
kernels on AArch64 HVF in 38.7 seconds and x86-64 TCG in 81.7 seconds.
Both guests matched the snapshots and signed changes to `/proc/PID/stat`
while a UID 1000 worker faulted in and then unmapped 64 anonymous pages.
They also checked a blocked worker's zero delta, direct and admin command
access, and refusal after process exit, UID mismatch, loss of permission or
a substituted procfs file.

The complete proof and its fresh restoration matched all 91 typed inventory
entries. The archive is at
`~/.local/state/vinix/section18-process-resident.L3AjUj/process-resident.tar.gz`.
Its SHA-256 is
`3e2d0b4671df394bf03777c0df38e2007cee8543a5321bbae1f9fc956afb22d9`.

### Read per-process page faults

```sh
vinix-admin diagnostics process-page-faults-json PID
vinix-admin diagnostics process-page-faults-delta-json PID SECONDS
```

The same subcommands are available directly through `vinix-diagnostics`.
The version 1 JSON report contains `pid`, `minor_faults` and `major_faults`.
The totals cover the selected process and all its threads, including threads
that exited. Reaped child processes have separate counters.

The interval command reports the increase in each counter and the actual
monotonic `elapsed_ms` for a requested interval of 1 to 10 seconds. A measured
zero is `0`. Both commands check protected task access and the live process
identity around each read. If access is revoked, the process exits or changes
identity, or a counter goes backwards between samples, the command exits with
an error and empty standard output. These samples stay out of the journal.

#### Process page-fault report qualification

Revision `87caeab9a` passed 18 diagnostics and administrator CLI test files.
Four focused files also passed with AddressSanitizer and UndefinedBehaviorSanitizer.
The tests verified unsigned counter width, real zeroes, nonmonotonic samples,
changed accounting identity and command arity.

The packaged `process-diagnostics` fixture passed in 29.7 seconds on AArch64
HVF and 73.3 seconds on x86-64 TCG using kernels from `14021c7db`. An ordinary
worker touched 32 anonymous pages after the first interval sample. Its
cumulative and interval reports matched the selected `/proc/PID/stat` fields,
and a subsequent idle interval measured zero minor and major faults. Both
guests also checked empty output for an exited process, permission revocation,
and a substituted procfs file. The ordinary account was refused for PID 1.

The native logs, guest build and boot workspaces, and kernel pins are in
`~/.local/state/vinix/section18-diagnostics-page-faults.e0kzNl/page-faults.tar.gz`.
The archive matched the original and restored workspaces. Its SHA-256 is
`b008aaa2690ca86db5dd1e9f6e98e60a0244a47ea44ee0243927756710d55827`.

### Read per-process I/O counters

`vinix-diagnostics process-io-json PID` and `vinix-admin diagnostics
process-io-json PID` print the same version 1 JSON report. The report shows
the caller-visible `pid`, `logical_read_bytes`, `logical_write_bytes`,
`disk_read_bytes` and `disk_write_bytes`. Kernels publishing network and
scheduler accounting also supply `network_received_bytes`,
`network_sent_bytes`, `event_wakeups` and `idle_dispatches`. A measured zero
appears as `0`. Optional counters are omitted if the kernel lacks them.

Each count is cumulative for the selected process. Logical byte counts cover
bytes transferred by successful regular-file reads and writes. Disk counters
count bytes attributed to storage requests, and network counters count payload bytes.
Event wakeups and idle dispatches count attributed events. The process can
run while the kernel reads the counters, so the fields may be sampled a
short time apart.

The command reads the protected process I/O file using the caller's current
credentials. It requires the same live accounting identity on both sides of
the read. On a denied or invalid sample it exits with an error and leaves
standard output empty. Successful output contains only counters and the
caller-visible PID, and is separate from the journal.

### Measure per-process I/O over an interval

`vinix-diagnostics process-io-delta-json PID SECONDS` and
`vinix-admin diagnostics process-io-delta-json PID SECONDS` measure changes
to the same counters over a requested interval of 1 to 10 seconds. Each
reported counter is the increase between two samples, and `elapsed_ms`
reports the actual monotonic interval. An optional counter is included only
if it was available in both samples. A measured increase of zero is `0`.

Both reads must pass process inspection and identify the same live process.
An exit, a changed identity, revoked read access at the second sample, or a
counter going backwards makes the command fail with empty standard output.
The samples stay out of the journal.

### Inspect a process resource group

```sh
vinix-admin diagnostics process-group-json PID
vinix-diagnostics process-group-json PID
```

The version 1 report gives the process's cgroup path relative to the
caller's cgroup namespace, with its direct and subtree process counts.
Where available it also gives hierarchical CPU usage and quota, task usage
and limits, current and peak memory charges, and completed disk I/O.
An unlimited `cpu_limit` has a `period_us` and omits `quota_us`. A task
limit of `-1` means unlimited. Absent controller values are unavailable.

When the verified `resource.pressure` control is available, `pressure_events`
reports cumulative `memory_high`, `memory_max`, `swap_max`, `cpu_throttles`,
and `io_throttles` counters. These count pressure events reported for the
selected group. A zero is a verified count. Individual unreadable fields are
omitted, and a group without a readable pressure control has no
`pressure_events` object.

The command uses the caller's process-inspection permissions. It verifies the
group's count-file device and inode against the process's kernel identity,
then reads authorized controls from the same open cgroup directory. It checks
the process and group identity again before printing output. Individual
controllers can reflect different instants within the sample.
[Resource group controls](resource-groups.md)

### Read a process group's CPU and memory-node placement

```sh
vinix-admin diagnostics process-group-placement-json PID
vinix-diagnostics process-group-placement-json PID
```

The version 1 report includes `pid`, the caller-relative `cgroup` path and
the verified `configured_cpus`, `effective_cpus`, `configured_memory_nodes`
and `effective_memory_nodes` lists. CPU and memory-node lists use the cgroup
ID and range syntax, such as `0-3,7`. An empty configured list means the
group uses its inherited or default selection. The effective lists describe
the selection the kernel publishes for the group.

`available_controllers` gives the controllers available to that group.
`enabled_controllers` gives the ones the group has enabled for its children.
Each controller list is a space-separated string. A verified empty list is
`""`. The report omits an individual list if the control is unreadable,
invalid or mounted over by another file. A failed process or group identity
check leaves standard output empty. The command runs with the caller's
process-inspection rights and leaves the report outside the journal.

#### Process group placement qualification

Revision `9ea384979` passed all 25 native diagnostics, controller and
administrative CLI test files with manual memory management. Three focused
test files also passed AddressSanitizer and UndefinedBehaviorSanitizer.

The packaged `process-group-report` scenario passed on AArch64 HVF and
x86-64 TCG with the pinned `14021c7db` kernels. Both guests verified parent
CPU settings inherited by a child group, an explicit child memory-node
selection, and available controllers changing when the parent enabled or
disabled memory for its children. Same-device bind mounts over individual
controls caused only those fields to be omitted. Replacing the group count
file withheld the entire report. An ordinary account could inspect its own
process group through `vinix-admin` and was denied access to a foreign
process. The existing pressure and interval scenarios also passed on both
architectures.

The complete proof and its fresh restoration matched 111 typed inventory
entries. The archive is at
`~/.local/state/vinix/section18-group-placement.Go5sVU/process-group-placement.tar.gz`.
Its SHA-256 is
`3670ffc91104f0dcfb351497f4a72209422118a8891887555dd3b63a2e3d6381`.

### Read a process group's memory and swap

```sh
vinix-admin diagnostics process-group-memory-json PID
vinix-diagnostics process-group-memory-json PID
```

The version 1 report includes `pid` and the caller-relative `cgroup` path.
`current_bytes` and `peak_bytes` are hierarchical memory charges from the
verified pressure snapshot. `anonymous_bytes` and `kernel_bytes` are the
separately measured breakdown. `swap_bytes` is the group's logical swap charge.
The report also includes cumulative memory high, memory max, and swap max
events, plus `oom_events`, `oom_kill_targets`, and the verified `oom_policy`
of `largest_process` or `whole_group`.

`memory_high`, `memory_max`, and `swap_max` are omitted when unavailable.
A finite setting includes `bytes` and `unlimited: false`, including a zero
swap limit. An unlimited setting has `unlimited: true` and omits `bytes`.
The global root has no group swap limit, so the command also leaves its swap
usage unavailable to avoid a walk of all process page tables.

The command verifies the caller's process-inspection access and the cgroup
identity before and after reading. Each control is resolved from the verified
group directory. An unreadable, invalid, or substituted control leaves its
fields unavailable independently. An identity or access failure leaves
standard output empty. The report stays outside the journal.

#### Process group memory qualification

Revision `d57b4a33f` passed 26 native diagnostics, controller, and
administrative CLI test files with manual memory management. Three focused
test files passed AddressSanitizer and UndefinedBehaviorSanitizer.

The retained peak-memory kernels passed the packaged group report and
pressure scenarios on AArch64 HVF and x86-64 TCG. Both guests matched the
published peak and charges to the controls, distinguished a zero swap limit
from an unlimited memory limit, and read the whole-group OOM policy. Binds
over individual controls withheld those fields while the other values
stayed readable. The group identity and ordinary-account checks also passed.
Both architectures passed the report with the older `14021c7db` kernels,
where the absent peak was omitted from the report.

The complete proof and its fresh restoration matched 178 typed inventory
entries. The archive is at
`~/.local/state/vinix/section18-group-memory-report.xTIASx/process-group-memory.tar.gz`.
Its SHA-256 is
`ba78be96a5afeebaae90763b95426cc743af23597ace201b367327c97ecc91f9`.

Fixture revision `d01ab3248` starts the memory-report workers in fresh
address spaces. Vinix divides anonymous charges among the owners of shared
copy-on-write pages, so a fork-only worker's charge could change when the
test harness touched a shared page. The exact counter comparisons passed
on AArch64 HVF and twice on x86-64 TCG with the revised workers.
The restored 126-entry replay archive is at
`~/.local/state/vinix/section18-group-io-limits.N407r4/group-memory-worker-replay.tar.gz`
with SHA-256 `45cc1facc42e1e02108b6677eb84163d184559bd02de14cfb42d1872e825eaa8`.

### Read a process group's topology and freeze state

```sh
vinix-admin diagnostics process-group-topology-json PID
vinix-diagnostics process-group-topology-json PID
```

The version 1 JSON report includes `pid` and the caller-relative `cgroup`
path. `descendants` counts live descendant groups, including empty ones.
`populated` reports whether any process is present in the group or its
subtree. `freeze_requested` is the selected group's own freeze setting.
`frozen` is the effective state reported by the kernel, which can also come
from an ancestor. The controls can change between reads.

`max_descendants` and `max_depth` are the settings for the selected group.
A finite limit includes `value` and `unlimited: false`, including a zero
limit. An unlimited setting includes only `unlimited: true`. These settings
describe the selected group, and an ancestor can impose additional limits.

An unavailable or substituted control leaves its fields omitted while
verified zero counts and false flags remain in the report. The command
checks the caller's inspection access and the cgroup identity before and
after reading. A failed identity or access check exits with empty standard
output.

#### Process group topology qualification

Revision `7d79d2287` passed all 27 native diagnostics, controller, and
administrative CLI test files. Three focused files passed with
AddressSanitizer and UndefinedBehaviorSanitizer.

The guest command and its administrator alias passed the group report
scenario on AArch64 HVF and x86-64 TCG. The parent reported both children,
including an empty group. The child reported a zero descendant limit, an
unlimited depth setting, and effective freeze inherited from the parent.
The guests also checked thaw, ordinary-user access, empty output on refusal,
and independent field omission when same-device binds replaced controls.

The complete archive and fresh restoration matched 79 typed entries.
The archive is at
`~/.local/state/vinix/section18-group-topology.IC8viF/process-group-topology.tar.gz`,
with SHA-256 `3b8c58201a5a272aa0638d8b822b6224577f1594b090438fd26c5404e60e528f`.
A separately restored source and log summary is stored at
`~/.local/state/vinix/section18-group-topology.IC8viF/process-group-topology-summary.tar.gz`,
with SHA-256 `ef788081172bd36222ebd3c039a4a00f4b40f009417965ee988f956427bf80f8`.

### Read a process group's per-device I/O limits

```sh
vinix-admin diagnostics process-group-io-limits-json PID
vinix-diagnostics process-group-io-limits-json PID
```

The version 1 report identifies the `pid` and the caller-relative `cgroup`
path. `devices` lists up to 32 devices with local finite settings, sorted
by numeric `major` and `minor`. Each device includes its finite
`read_bytes_per_second`, `write_bytes_per_second`, `read_ops_per_second`,
and `write_ops_per_second` settings. An omitted rate on an included row
means that rate is unlimited in this group. An ancestor can impose its own
limits.

An empty `devices` array means the verified group has no local finite
settings. The report omits `devices` if the control is absent, invalid, or
substituted. The command rechecks the process and group identities and the
caller's inspection access before printing. A failed identity or access
check exits with empty standard output.

#### Process group I/O limits qualification

Revision `f6740a7e1` passed 28 native diagnostics, controller, and admin CLI
test files. Three focused files passed with AddressSanitizer and
UndefinedBehaviorSanitizer. Activity Monitor passed 118 integration and 16
lifetime tests, including repeated group sampling with zero retained bytes.

AArch64 HVF and x86-64 TCG verified two devices with different finite
rates, including a 64-bit maximum rate and a cleared device. Both guests
distinguished an empty child control from an unavailable one, checked
same-device substitution, and verified ordinary-user access and refusal.
The disk throughput scenario also passed on both architectures with two
emulated disks. The broader diagnostic x86-64 report passed on replay
after an intermittent memory-stat mismatch across separate reads.

The complete archive restored all 129 typed entries and all ten executable
checksums. It is stored at
`~/.local/state/vinix/section18-group-io-limits.N407r4/process-group-io-limits.tar.gz`
with SHA-256 `0e9677ae06192496c09019ddc3fd32888d56a9ef1f00a54fb743decd148d9916`.

### Measure process group activity over an interval

```sh
vinix-admin diagnostics process-group-delta-json PID SECONDS
vinix-diagnostics process-group-delta-json PID SECONDS
```

The version 1 report measures changes in the verified cgroup's hierarchical
CPU counters, task quota denials, completed disk bytes and operations,
and the five `pressure_events` counters over 1 to 10 seconds. `elapsed_ms`
gives the measured monotonic interval. Each reported counter has a verified
reading at both endpoints. An unchanged counter reports zero.

Each endpoint uses the caller's process-inspection permissions and verifies
the selected process and its group. The report requires the same process
identity, cgroup path and count-file identity at both endpoints. A counter
rollback or a failed verification leaves standard output empty.

### Wait for a process group pressure notification

```sh
vinix-diagnostics wait-process-group-pressure PID SECONDS
```

The command acknowledges the initial `resource.pressure` snapshot of a
verified cgroup and waits 1 to 30 seconds for its next notification. The
version 1 JSON gives the initial generation, the elapsed wait in
milliseconds, and a status of `changed` or `timeout`. A change includes
the new generation and the controller snapshot, including pressure level,
memory and task limits, and throttle and quota event counters.
An unlimited memory or task limit is encoded as `18446744073709551615`.

The read and wait use the same open pressure file. The kernel can coalesce
several changes into one notification. The command checks the caller's
process-inspection permissions and the cgroup again before printing,
including on timeout. The watched group needs a visible `resource.pressure`
control, which is available for groups below the global cgroup root.
[Resource pressure notifications](resource-groups.md)

### Observe process group pressure changes

```sh
vinix-diagnostics observe-process-group-pressure PID SECONDS MAX_UPDATES
vinix-admin diagnostics observe-process-group-pressure PID SECONDS MAX_UPDATES
```

Observe one verified cgroup for 1 to 30 seconds and request up to 32 updates.
One version 1 JSON report contains `pid`, `cgroup`, the total `elapsed_ms`,
the `initial` controller snapshot, and an ordered `updates` array. Each
update pairs a controller `snapshot` with its `elapsed_ms` since observation
started. `limit` means the requested number of updates arrived. `timeout`
means the observation reached its deadline and can still include updates.

The command polls and acknowledges generations through one open pressure
file. Generation gaps can occur when the kernel coalesces changes. The
caller must retain permission to inspect the selected process, and its
verified cgroup must match at each check. Failed verification produces an
error before the JSON report. The pressure commands use the caller's
credentials when invoked through `vinix-admin`.

### Observe pressure for one resource

```sh
vinix-diagnostics observe-process-group-pressure-for PID SECONDS MAX_UPDATES RESOURCE
vinix-admin diagnostics observe-process-group-pressure-for PID SECONDS MAX_UPDATES RESOURCE
```

Choose `memory` for changes to memory pressure level, configured thresholds
or their event counts. Use `swap` for swap limit events, `cpu` or `io` for
throttle events, or `tasks` for task quota changes and denials. Ordinary
changes in memory usage, swap usage or task counts leave these filters idle.

The report adds the selected `resource` to the observation JSON. It keeps
the initial snapshot and the full snapshots for matching updates. The
observer acknowledges unrelated notifications but they do not use the update
limit or extend the deadline. The caller's access and cgroup binding are
checked even when a notification is omitted.

### Export process group pressure counts

```sh
vinix-diagnostics export-process-group-pressure PID SECONDS MAX_UPDATES
vinix-admin diagnostics export-process-group-pressure PID SECONDS MAX_UPDATES
```

The export observes one authorized process group for 1 to 30 seconds and
counts up to 32 updates. Version 1 JSON reports `update_count`,
`memory_updates`, `swap_updates`, `cpu_updates`, `io_updates` and
`task_updates`. `status` is `limit` when the observation reaches the requested
number of updates and `timeout` when the interval ends. A timeout can include
zero or more updates.

Each resource count uses the same change criteria as the resource filter.
One observed update can count toward several resources. The kernel can
coalesce changes, so the report counts observed transitions. The shareable
output omits the PID, cgroup path and identity, generations, timing, pressure
levels, controller values and snapshots. Both entry points use the caller's
credentials and print no counts if verification fails.

### Observe a task over time

Use `observe` to investigate a suspected stall. It takes an initial snapshot,
then samples the same task once per second for the requested 1 to 30 seconds.

```sh
vinix-diagnostics observe 2471 5
vinix-diagnostics observe 2471 --thread 2476 5
vinix-diagnostics observe 2471 --thread 2476 5 --stack
vinix-admin diagnostics observe 2471 5
```

The version 1 JSON report contains a `samples` array. Each entry has an
`elapsed_ms` timestamp relative to the start of the observation and a `task`
object in the same format as `inspect`. Repeated sleeping samples with the
same syscall number can help identify a wait. Normal idle tasks can also show
that pattern.

Add `--stack` to capture the user stack at each interval on kernels with
`/proc/PID/user_stack` support. Each sample includes a `stack` object in the
same format as the standalone `stack` command. Resolve all the stacks offline
from the complete observation using stable executable maps and pinned ELF
bytes. The syscall and stack are consecutive reads and the task can run between
them. The command samples the task without pausing it.
[Offline symbolization](user-stack-symbolization.md#resolve-a-task-observation)

Each sample rechecks access through the original task descriptors. If a sample
fails because the target exited, replaced its image, or became inaccessible,
the command fails without printing a partial report. The samples stay out of
the diagnostic journals and aggregate export.

Use `vinix-diagnostics observe-summary PID [--thread TID] SECONDS` to share
counts from an authorized observation. The version 1 JSON reports total
`samples` and counts for the running, sleeping, stopped and zombie states.
`longest_sleeping_syscall_run` counts the longest run of consecutive sleeping
samples at the same known syscall. A sample in another state or without a
known syscall ends the run. A repeated wait can occur during normal idle
operation.

This command uses the same observation interval, pinned task reader and
permission checks as `observe`. The report contains only the aggregate counts
and run length. It is printed after every sample succeeds.
Use `vinix-admin diagnostics observe-summary PID SECONDS` for a process summary
through the administration CLI.

### Export scheduling counts for all threads in a process

```sh
vinix-admin diagnostics observe-threads-summary PID SECONDS
vinix-diagnostics observe-threads-summary PID SECONDS
```

Choose an interval from 1 to 10 seconds. The command takes an initial
sample of up to 128 threads and samples the same group once per second.
The version 1 JSON reports `thread_count`, the number of `samples` per
thread, and `states` summed across all threads and samples.
`threads_with_repeated_sleeping_syscall` counts threads with at least two
consecutive sleeping samples at the same known syscall. The longest such
run, including a single known sleeping sample, is reported in
`longest_sleeping_syscall_run`. Repeated waits can occur during normal idle
operation.

The collector pins the kernel inspection descriptor for every thread and
checks process identity, thread membership and the caller's permissions
throughout the interval. A failed check, including a thread exit, returns an
error with empty standard output. The report contains only counts and
omits process and thread IDs, syscall numbers, addresses and raw samples.

### Sample a user stack

Use `stack` when investigating a blocked process or thread. It needs a kernel
with `/proc/PID/user_stack` support and uses the same credentials as its caller.

```sh
vinix-diagnostics stack 2471
vinix-diagnostics stack 2471 --thread 2476
vinix-admin diagnostics stack 2471
```

The version 1 JSON object reports `pid`, `tid`, `status` and `frames`.
`sampled` gives up to 16 hexadecimal instruction addresses in walk order,
starting with the user program counter saved at syscall entry. `running` means
the kernel had no stable in-flight sample. `unavailable` means it could not
validate the initial frame. Both outcomes give an empty frame list.
The walk is best effort and may stop early when the program omits frame
pointers or a frame is unreadable. The command prints to the caller's output
and keeps the addresses out of journal records and aggregate export. Use the
offline symbolizer with the map and exact ELF bytes from the sampled process
to resolve addresses to function names and offsets. With embedded DWARF,
`--source-lines` adds file, line and column.
[Kernel stack sampling](../tests/process-inspection/README.md#blocked-user-stack-samples) · [Offline symbolization](user-stack-symbolization.md)

### Read final counters for recent process exits

```sh
vinix-admin diagnostics process-exits-json
vinix-diagnostics process-exits-json
```

The version 1 JSON object contains an `exits` array in newest-first order.
It includes successful exits, nonzero exits, and signal deaths. Each row
contains the PID visible to the caller, a boot-local decimal `accounting_id`
string that distinguishes reused PIDs, exit uptime in milliseconds, and
either `exit_code` or `signal`.

The final counters are `cpu_ns`, `gpu_ns`, `peak_rss_bytes`,
`network_received_bytes`, `network_sent_bytes`, and `event_wakeups`.
`gpu_ns` is omitted when kernel GPU accounting is unavailable. A reported
zero means the process had no recorded GPU time. Network counters measure
INET socket payload bytes.

The kernel retains up to 256 process exits across the system during the
current boot. The report uses the same caller credentials, namespace, and
dumpability checks as `failures`. Both commands send the private records
only to their standard output. Use `export-failures` for shareable counts.

### Export aggregate process exit resource use

```sh
vinix-admin diagnostics export-process-exits
vinix-diagnostics export-process-exits --uptime-from-ms 12000 --uptime-to-ms 18000
```

The version 1 report counts successful exits, nonzero exits, and signal
deaths. For the matching exits it sums lifetime CPU time, INET socket
payload bytes sent and received, and event wakeups. `max_peak_rss_bytes`
is the largest individual peak resident memory value. `gpu_ns` sums the
GPU times available for the `gpu_samples` eligible records and is omitted
when that count is zero.

The direct command accepts either or both inclusive bounds on process exit
uptime in decimal milliseconds. The administrative command includes all
retained exits visible to its caller. Both use the current boot's retained
exit ring and publish only aggregate values to standard output. An empty
selection has zero counts and zero totals for the available counters.

### Review recent process failures

```sh
vinix-diagnostics failures
vinix-admin diagnostics failures
```

The command lists recent signal deaths and nonzero exits, including programs
started outside Vinix supervision. The version 1 JSON report gives each PID,
its boot-local `accounting_id`, uptime in milliseconds, and the signal or exit
code. The kernel keeps the latest 256 process exits across the system for the
current boot and filters the snapshot using the caller's process-inspection
permissions. A signal can reflect an intentional stop by another process.
Only the local command's output contains this report.

### Export process failure counts

```sh
vinix-admin diagnostics export-failures
vinix-diagnostics export-failures --uptime-from-ms 12000 --uptime-to-ms 18000
```

The version 1 JSON contains the total `nonzero_exits` and a `signal_deaths`
list with counts by signal number. The command uses the caller's existing
process-inspection permissions and the current boot's retained exit ring.
The direct command accepts either or both inclusive uptime bounds in decimal
milliseconds. The administrative alias summarizes all accessible retained
exits. The export contains only counts and signal numbers.

### Read retained user crash stacks

```sh
vinix-diagnostics crashes
vinix-admin diagnostics crashes
```

The kernel samples a dumpable process before releasing its address space
when an unhandled userspace CPU exception or a process-killing seccomp
filter verdict ends it. This also works for programs launched outside
desktop supervision. For a seccomp process kill the report gives signal
31 (`SIGSYS`) and starts at the rejected syscall instruction. For a CPU
exception the first address comes from the saved userspace instruction
pointer. The readable frame chain can contribute up to 15 more validated
executable addresses from resident pages. The kernel applies the dumpability
requirement to every record, including those read by root.

The read-only command returns version 1 JSON. Each record contains the
PID, signal, boot-local `accounting_id`, uptime in milliseconds, and the
addresses. Use the accounting ID to match a record to the exit summary.
The same process-inspection coverage applies on every read, including UID,
PID namespace and mandatory-domain checks. Records share the kernel's
256-entry boot-local exit ring. The address lists appear only in this local
report. The best-effort frame walk can return just the initial address.
To resolve the addresses after exit, save the process status, executable
maps, boot ID and exact ELF files before it faults. [Resolve a retained crash stack](user-stack-symbolization.md#resolve-a-retained-crash-stack)

### Export user crash counts

```sh
vinix-admin diagnostics export-crashes
vinix-diagnostics export-crashes --uptime-from-ms 12000 --uptime-to-ms 18000
```

The version 1 JSON has a `signals` list with one `signal` and `count` pair
per observed signal, in ascending signal order. The command counts records
from the same permission-filtered crash table as `crashes`. Each count
covers the caller's retained samples from the current boot. The direct
command accepts either or both inclusive uptime bounds in decimal
milliseconds. The administrative alias covers the entire retained table
visible to the caller.

The export omits addresses, process identifiers and timestamps. An empty
`signals` list means no accessible samples match the requested window.
Use `export-failures` to include other retained signal deaths and nonzero
exits.

## Verification

Run the journal's native tests and the desktop service integration suite.

```sh
v -cc clang -gc none -manualfree -d track_heap -stats \
  -o /tmp/vinix-diagnostics-test desktop/diagnosticlog/store_test.v
v -nocache run desktop/tools/test-services.v
```

Run the tail command against a private fixture on a native host as an ordinary
user.

```sh
v -cc clang -gc none -manualfree -enable-globals \
  -path '@vlib|@vmodules|.|tools/accounts' \
  -o /tmp/vinix-diagnostics desktop/services/diagnostics
v -cc clang -path '@vlib|@vmodules|.' \
  run tests/diagnostics/tail-native.v /tmp/vinix-diagnostics
```

The QEMU fixture exercises the production CLI and boot helper alias against
the real kernel. It verifies first-frame detection using the console graphics
mode transition and checks that the ordinary account can read the boot stamp
while retaining its write and journal restrictions. The live filesystem
refuses an installed-slot receipt. The fixture also confirms
that local reports and export preserve their respective scopes.

```sh
v -nocache -path '@vlib|@vmodules|tests/hardware-platform' \
  run tests/diagnostics/run.v --arch aarch64 --kernel /path/to/kernel --scenario diagnostics
```

Use `--arch x86_64` and an x86_64 kernel for the same scenario on amd64.
The controller uses the [hardware test compiler and emulator options](../tests/hardware-platform/README.md).

Use `--scenario process-diagnostics` with a kernel that supports blocked
syscall and user-stack snapshots. The guest samples a pipe-blocked process
and thread as UID 1000, checks a stopped process and verifies permission
refusal for a root-owned process and a same-user process with dumpability
disabled. It also checks exited-task refusal, compares the frames with the
corresponding kernel sample, and checks that stack collection leaves aggregate
export unchanged. The syscall summary omits registers and arguments. The guest
also verifies that the retained failure report gives the ordinary account its
reaped signal and nonzero exit, excludes normal, foreign-owned and non-dumpable
exits, and keeps the aggregate journal private. It checks crash counts by
signal, exact inclusive uptime bounds and refusal of a scope override.

Use `--scenario syscall-policy-crash` with a matching kernel and diagnostics
utility to test the seccomp stack. The ordinary account's fatal process-kill
report starts at the actual syscall instruction and shares the exit report's
accounting ID. The fixture checks an ineligible foreign process, a
non-dumpable process, a thread-only filter kill and a user-sent `SIGSYS`, and
compares aggregate journal export before and after. The crash export counts
the eligible process kill for the caller.

The `syscall-policy-crash`, `process-diagnostics`, and `diagnostics` guest
scenarios passed on AArch64 HVF and x86-64 TCG with both kernels built from
the changes in `14021c7db`. Five native diagnostics and admin test files
passed, and the four diagnostics test files also passed with sanitizers.
The kernels, test inputs, guest logs, and source patch are retained in
`~/.local/state/vinix/section18-seccomp-crash.4nCGcN/proof`. The verified
`proof.inventory.json` beside that directory has SHA-256
`6156124730a166e63168e448ca48ef37c946599f930cb104169a1b191389d624`.

Before stack sampling was added, `process-diagnostics` and `diagnostics`
passed on AArch64 HVF and x86-64 TCG on December 1, 2026. The userspace
source base was `b7a4e8087`.
The retained workspaces contain the tested source patch, kernels, build
outputs and serial logs. Their verified inventory receipts are stored beside
each workspace under `~/.local/state/vinix/`.

| Architecture | Workspace | Inventory receipt SHA-256 |
| --- | --- | --- |
| AArch64 | `pdi18a4` | `d06e4e854f5f99e545e99710938c6344954cc32aa43d16d9c758210dd141da52` |
| x86-64 | `pdi18x4` | `1325ada179bd2ea8f0e19de276e5b39997553df90c9fb8447bceb08984cb4631` |

Both scenarios passed again with stack reporting in `c69c7fb04` on
AArch64 HVF and x86-64 TCG. The four focused host tests passed under
AddressSanitizer and UndefinedBehaviorSanitizer. The QEMU runs used the
previously qualified stack-sampling kernels, and each ELF matched its
retained kernel checksum. The complete runner workspaces and host sanitizer
log are in `~/.local/state/vinix/section18-diagnostic-stack/stack-diagnostics-workspace.tar.gz`.
The archive was compared with the original workspace and has SHA-256
`a3599bc3dfb53e6d39dfc84a12f31df33f7b2c22b60713aad28e2accd12082ea`.
[Kernel qualification](../tests/process-inspection/README.md#blocked-user-stack-samples)

Revision `f70ddc9b9` added the retained failure report and passed
`process-diagnostics` on AArch64 HVF and x86-64 TCG. The wait-status parser
passed AddressSanitizer and UndefinedBehaviorSanitizer checks. The native
service build and all 92 Activity Monitor host checks also passed. The
AArch64 Activity app was cross-compiled and published after the app builder
used `TMPDIR` for its large temporary source tree.

The complete runner workspaces, source changes, host logs and published
Activity executable are in
`~/.local/state/vinix/section18-retained-failures/retained-failure-workspace.tar.zst`.
The saved archive was decoded and its contents matched the original
workspace. Its SHA-256 is
`90240657e5e798a8a3b42a2c05914ef01eb042de5c0dfb05599de30c0976ec55`.

The retained crash stacks in revision `85ad0193e` passed
`process-diagnostics` and `diagnostics` on AArch64 HVF and x86-64 TCG.
The guests matched the initial address to the faulting function and the
accounting identity to the retained exit summary. An ordinary account only
saw its own eligible crash. Non-dumpable processes, including one queried
by root, and the same signal delivered asynchronously produced no stack.
The aggregate journal output was compared before and after the checks. The
AArch64 breakpoint produced seven validated frames and the x86-64 illegal
instruction produced one. All three native diagnostics test suites passed.

The verified complete workspaces, kernel ELFs, generated C, source patch,
and logs are in `~/.local/state/vinix/section18-crash-stack/crash-stack.tar.zst`.
The decoded archive matched every source workspace entry and its metadata.
The compressed SHA-256 is
`c4b7089f0825819c4f692ddde90f6cf6cb39c78d152d3476d603f1eb06f30190`.

The desktop's app-process integration fixture also has an
`--app-diagnostics-integration` mode. It launches real children that die,
fail or stop communicating at selected points. It checks that a successful
close, an application error reply and a closed pipe alone produce no failure
report. It verifies the journal and redacted counts after automatic cleanup.
The host app-process integration in `desktop/tools/test-new-utilities.sh`
runs these checks. When a static Linux build of the same fixture is available,
set `VINIX_APP_DIAGNOSTICS_BINARY` to its absolute path for the QEMU command
above. The guest requires the app-process assertions to pass as UID 1000.

The hosted desktop fixture in `tests/wine-host/desktop-check.v` launches real
bridge stand-ins through the production launcher and checks crash, nonzero
exit, malformed status, explicit close, missing and delayed probe replies,
older bridges and redacted aggregation. Rebuild `vinix-wine-host` along with
the desktop to use hosted client status and bridge health reporting.
The [Wine host status check](../tests/wine-host/README.md) also exercises the
generated bridge functions with real wait statuses, a closed reader, and an
instrumented Xlib round trip.

On 2026-12-01, both bridge architectures built and the native status check
passed. An isolated desktop fixture linked without sanitizers passed the
hosted diagnostics assertions. The broader Wine host sanitizer run hit the
same null-call fault on the candidate and baseline `b065a3c0c`. The generated
code, ELF files and logs are in
`~/.local/state/vinix/section18-hosted-diagnostics.7FofYi`. The verified adjacent
`.inventory.json` has SHA-256
`536f47fc6df8fc6919d53ab07062877d1366cca6f126c1b0f45e09f1bae13454`.

The bridge health fixture passed on 2026-12-01 with the updated hosted
desktop test under AddressSanitizer and UndefinedBehaviorSanitizer. The
generated bridge check verified the synchronization call and a peer closing
before the reply. Both target bridge binaries built. The generated code,
binaries, and logs are in `~/.local/state/vinix/section18-x11-health.mbHkXX`.
The verified adjacent `.inventory.json` has SHA-256
`aec4cf9c92f17651932eb977ad6d671246d8adf2088a31b0ed2451e1f647d846`.

Native AArch64 and x86-64 guests also ran an authenticated X11 bridge and
`xclock`. A diagnostic test entry drove the desktop's production launch,
health polling and journal code under UID 1000. Pausing Xvfb caused one
round-trip timeout, resuming it let the probe recover, and signaling `xclock`
produced a correctly attributed crash report. The fixture also checked
private-surface cleanup and redacted export.
[Native hosted X11 diagnostics](../tests/wine-host/README.md#native-guest-diagnostics)

The native journal tests passed on 2026-12-01, including zero retained
bytes across 100 repeated reports. The desktop service integration suite
recorded a real supervised process death. The QEMU scenario passed on
both architectures with the guest programs built from this change. The
kernel inputs, media, serial receipts and `SHA256SUMS` are under
`~/.local/state/vinix/section18-diagnostics-arm64` and
`~/.local/state/vinix/section18-diagnostics-amd64`.

The application fixture passed on the host and as UID 1000 under native
AArch64 and x86_64 QEMU. The broader host app suite hit a Files first-build
timeout on both the candidate and baseline `5d887ec00`. The complete retained
workspaces, including the kernels, guest binaries, exact source patch against
that baseline, and host comparison logs, are under `~/.local/state/vinix`.

| Architecture | Workspace | Inventory SHA-256 |
| --- | --- | --- |
| AArch64 | `section18-app-diagnostics-arm64-qualified` | `10588f5c3cc641e5c7ac425c08f742e74144df2ba0c8a35487d3174199dce3a5` |
| x86_64 | `section18-app-diagnostics-amd64-qualified` | `ba7152ed8acf4aacc88ac285527be511ed07a332545a303b41c38f5f05887f91` |

### Task observation qualification

Revision `2d19db05c` passed `diagnostics` and `process-diagnostics` on
AArch64 HVF and x86-64 TCG with the retained `85ad0193e` kernels. Both
guests sampled an ordinary user's blocked process and thread, rejected
a foreign process, and exited without a partial report when the target
disabled dumpability during collection. Aggregate export matched before and
after. Four native test files passed, including duration and arity checks.

The complete runner workspaces, source patch, test logs and kernel digests are
in `~/.local/state/vinix/section18-task-observation/task-observation.tar.zst`.
Its SHA-256 is `2cfb730c2d6358826c3397fd482c1b42807058af143eeef2355237452951aba0`.
The decoded archive matched the workspace's paths, file bytes, modes, types
and link targets.

The standard desktop service builder also staged static diagnostics binaries
for both architectures and installed the boot alias. Its full build outputs,
staged files and checksums are in `desktop-service-staging.tar.zst` beside the
guest archive. Its SHA-256 is
`857a90e6da1b16054b82ed7f5dcb1765608b7e21241aefb57569774ace41fb21`.

### Process thread inventory qualification

Revision `34fb04a24` passed all 17 native diagnostics and administrative
CLI test files. The thread-directory fixture also passed with
AddressSanitizer and UndefinedBehaviorSanitizer and manual allocation. It
checked numeric ordering, names and counts, duplicate rejection, and
refusal of a 129th entry.

The full `process-diagnostics` scenario passed from the detached revision
with the pinned `14021c7db` kernels on AArch64 HVF in 21.1 seconds and
x86-64 TCG in 47.0 seconds. Both guests checked the direct and administrative
commands for a worker sleeping in `read`, then verified that it disappeared
after `pthread_join`. The fixtures refused an uninspectable process as UID
1000, a same-procfs bind over the worker's `syscall` file, and invalid
arguments. Journal exports remained unchanged.

The source patch, native and guest logs, guest build workspaces, and kernel
pins are in
`~/.local/state/vinix/section18-thread-inventory.OwZjnG/thread-inventory.tar.gz`.
The archive and a fresh restoration matched the complete byte and metadata
inventory. Archive SHA-256 is
`f8b7a16101421e90d7080830309c84f0ae5c6dda1911b04770b7d145275dd24b`.

### Boot identity qualification

The scoped `b0e1f36bf` change on `c3a878226` passed the `diagnostics`,
`process-diagnostics`, `audit` and `admin` scenarios on AArch64 and x86-64
QEMU. Both guests verified a read-only UUID with offset reads, matched both
security rings, and kept the UUID across a guest wall-clock step. The private
journal retained legacy records, the current boot filter omitted historical
records, and export omitted the identifier. Another AArch64 boot produced a
different UUID. The standard desktop service builder staged both targets.

The first AArch64 run exposed excessive stack use while copying a security
event snapshot. The final kernel reserves one ring copy, with each retained
record initialized by the copy. The archive includes the fault witness, final
disassembly, both kernels, source patch, native tests and guest workspaces.

The decoded archive matched the original paths, file bytes, modes, types and
link targets. It is at
`~/.local/state/vinix/section18-boot-identity/boot-identity.tar.zst`.
Its SHA-256 is `d5ab9d020f562c803d00365e6ff37f944192a4ae6fc5e1f5e0cfae163ee3705e`.

The combined kernel paths from `b0e1f36bf` and the installed-slot change in
`d60707a9e` also built and passed `diagnostics` on both QEMU architectures.
The staged source and binary digests, build logs and complete guest
workspaces are in `combined-slot-kernels.tar.zst` beside the main archive.
The decoded archive matched its original workspace. Its SHA-256 is
`b5e904907db0a775a1989927ae4b1b9b853bb35c38fcccfbdbd64d2980e599af`.

### Live journal qualification

The scoped `c1762fe58` change on `7ec980336` passed native diagnostics and
admin dispatch tests and static production service builds for both targets.
AArch64 and x86-64 QEMU each passed `diagnostics` and
`process-diagnostics` using the retained boot-identity kernels. Root received
one new current-boot record through a pipe while `vinix-diagnostics` was
running. UID 1000 received one new session record via `vinix-admin` and was
denied system follow access. Both runs rejected invalid durations.

Native fixtures checked an initially empty journal, an interrupted append,
a writer holding the lock, ordered delivery across one rotation, and
explicit failure when retention removed the cursor. The manual-free fixture
measured at most 200 retained bytes over 100 append-and-follow samples.
The remaining two bytes per record come from EOF markers in the pinned
V JSON decoder.

The complete final guest workspaces, scoped patch, binary digests and
native and production build logs are in
`~/.local/state/vinix/section18-journal-follow/journal-follow.tar.zst`.
Its SHA-256 is `b580c55cf89accfd25ff6023cec4fe1aa6205b12b6faad090b5f4ebdba9ae8cc`.
The decoded archive matched the original paths, bytes, modes, types and
link targets.

The service builder at `c1762fe58` also staged both static binaries with
`SOURCE_DATE_EPOCH=1796198610` using the updated desktop build tools.
The binaries and build logs are in `fixed-epoch-service-build.tar.zst`
beside the guest archive. Its verified SHA-256 is
`f7267364b1e757a0fbf714be027b61252cb15b67e68d5b613281831d475ff6e2`.

### Stack observation qualification

The scoped `8891ae377` change on `015db9b2e` passed the native diagnostics
suite, six AddressSanitizer and UndefinedBehaviorSanitizer inspection tests
and both static production builds. The fixtures retained an initial
double-free witness and verified the corrected cleanup with the sanitizers.

AArch64 and x86-64 QEMU each passed the `diagnostics` and
`process-diagnostics` scenarios against the retained boot-identity kernels.
Both guests compared consecutive samples from a blocked process and a
separate thread to their kernel frame lists. They also checked that
observations without `--stack` omitted frames, a foreign UID was denied,
and revoking dumpability during an authorized observation left stdout empty.
The diagnostics aggregate export matched before and after the samples.

The source patch, binaries, sanitizer and production logs, and final guest
workspaces are in
`~/.local/state/vinix/section18-observe-stacks/observe-stacks.tar.zst`.
The decoded archive matched the retained paths, bytes, modes, types and
link targets. Its SHA-256 is
`16b7cffdfa366799a7b3d6134a911ac733d1faecb5580b897c8b39412701e957`.

Both scenarios also passed on the paired live IPv4 profile kernels from
`e4fb8cbfc` with the updated admin command table. The kernel patch, table,
digests and complete guest workspaces are in `ipv4-kernel-integration.tar.zst`
beside the original archive. Its verified SHA-256 is
`d3b0242f81aeaa1c931747f84b4cd96145cf9e34dbedbddce63082d0394048a9`.

### Journal filter qualification

The scoped `57c894dec` change on `93894a9f3` passed the native journal and
diagnostics suites, the manual-free heap check and static production builds
for both architectures. The journal fixtures checked that kind selection
still drains matching records in order across rotation.

AArch64 and x86-64 QEMU verified exact component and kind matching against
current and previous boot records. During a follow, the fixture appended
records that matched only one filter and one record that matched both.
Only the last record reached the pipe. Export retained the same aggregate
JSON schema, and UID 1000 could filter its session journal while system
access was denied.

The scoped patch, binaries, guest build and serial logs and host checks
are in `~/.local/state/vinix/section18-journal-filters/journal-filters.tar.zst`.
The guest runner retained generated media only on failure.
The decoded archive matched all retained paths, bytes, modes, types and
link targets. Its SHA-256 is
`1294a33c6ab0799ddc8e5975b1f5af4215fa922f5113560372b7246c3c9f5652`.

### Uptime window qualification

Revision `49a456ef6` passed the diagnostics scenario on AArch64 HVF and
x86-64 TCG with the retained `e4fb8cbfc` kernels. Both guests verified the
inclusive endpoints, excluded previous and untagged boot records at the
same uptimes, and matched the aggregate JSON exactly. UID 1000 selected a
single timestamp in its own session and was denied system journal access
for both commands. The guests rejected malformed, repeated and reversed
bounds, bounds without `--current-boot`, and bounds on `follow`.

The native diagnostic suites and manual-free journal heap checks passed.
The workspace also retains an initial AArch64 run that stopped at the
fixture's boot UUID check with an older kernel. The source patch, guest
binaries, kernel pins and logs are in
`~/.local/state/vinix/section18-diagnostics-uptime.D1KA3j`. Its verified
sibling `.inventory.json` has SHA-256
`4458e66edb958409fafd3cb01a03d30b6c9f0e9071a3a1d570ad1e38f71643d1`.

### Retained boot filter qualification

Revision `aabc6a5cc` passed the diagnostics scenario on AArch64 HVF and
x86-64 TCG with the retained `e4fb8cbfc` kernels. The fixture seeded a
previous boot and an untagged record in the rotated slot, then wrote live
records under the running kernel's UUID. The explicit selector returned
exactly the seeded record at its uptime, and explicit selection of the
running UUID matched `--current-boot`. Export returned only event counts.
UID 1000 could select its session records and received a permission refusal
for both system commands. Both guests refused malformed or conflicting
selectors and explicit boot selection on `follow`.

The four native diagnostics test files and all ten journal tests passed,
including the manual-free heap checks. A native export selected an explicit
UUID with the kernel boot-ID file absent and returned an empty counts array
for an empty journal.

The tested binaries, source patch, logs and kernel digests are retained in
`~/.local/state/vinix/section18-diagnostics-retained-boot.eBBR1W`. The
verified sibling `.inventory.json` has SHA-256
`591ca79060ada4f248857a749914b8ca4fe541d25331c4a2b74b108a643a4728`.

### Installed readiness qualification

Revision `9ee092d04` passed the diagnostics scenario on AArch64 HVF and
x86-64 TCG with the retained boot-identity kernels. The guest fixtures
seeded a previous boot stamp, removed it with the synchronous preparation
command, and switched the console to graphics mode. The boot probe then
published the running kernel UUID. UID 1000 could read the stamp and was
denied write access, preparation and reads from the private system journal.
The live-root guest refused an installed readiness receipt.

All seven native diagnostic and trial boot test files passed. The sanitized
init policy fixture checked that AArch64 PID 1 waits for preparation before
it starts the probe and graphical manager. The freestanding AArch64 init
linked, the x86-64 startup script passed syntax validation, and a native
package stage installed the boot helper alias and reused its build cache.

The source patch, guest binaries and workspaces, kernels and build logs are
retained in `~/.local/state/vinix/section18-first-frame.n1RxJv`. The verified
sibling `.inventory.json` has SHA-256
`b07af0ffc2f02a3d974c9f9ed21731589d64a6409094c0d687b182e9c1838d1f`.

### Process failure export qualification

Revision `430ab3110` passed `process-diagnostics` on AArch64 HVF and
x86-64 TCG with the retained `14021c7db` kernels. The privileged reader
counted the root fixture's nonzero exit and fatal signal. UID 1000 saw an
empty result before its own failures, then counted exactly its nonzero exit
and SIGKILL through `vinix-admin`. Equal uptime bounds selected just the
signal death. Both commands refused attempts to override the caller's scope.
The guest checked the export against its counts-only JSON schema.

All five native diagnostics and admin CLI test files passed with the regular
build and with AddressSanitizer and UndefinedBehaviorSanitizer. The source
patch, guest binaries, kernels and logs are retained in
`~/.local/state/vinix/section18-failure-export.lLWpdT/proof`. The verified
`proof.inventory.json` beside it has SHA-256
`4c8e763b20e7f384535f295dc7536638f7ac68314527fe358189b5ecaae91195`.

### User crash export qualification

Revision `51bff1bf8` passed `process-diagnostics` and `syscall-policy-crash`
on AArch64 HVF and x86-64 TCG with the retained `14021c7db` kernels. The
fixtures checked exact counts-only JSON under root and UID 1000, equal
uptime bounds, an empty window, and refusal of journal scope overrides.
They counted eligible CPU exceptions and process-killing seccomp verdicts.
All four runs ended in guest-initiated QMP shutdowns.

The four native diagnostics test files and the admin CLI test file passed
both normally and with AddressSanitizer and UndefinedBehaviorSanitizer.
The source patch, input pins, and complete guest workspaces are in
`~/.local/state/vinix/section18-crash-export.PejXnK`. The compressed
workspaces passed restoration against their typed inventory. The verified
sibling `.inventory.json` has SHA-256
`6bbb6033746cbcb8bb78b0c0f156acd84fbaf51f8b79aec4458df93ccc42c4bb`.

### Journal replay qualification

Revision `4f1566d24` passed `diagnostics` on AArch64 HVF and x86-64 TCG
using the retained `14021c7db` kernels. Each guest saw a matching retained
system record followed by a new one through a pipe while the command was
still running. Unmatched events were excluded and UID 1000 was denied
access to the system replay. The ordinary administrative follow command
streamed just the new event from its session.

Six native V test files passed. The eleven manual-free journal checks
included an append during replay, a torn record, and a rotation before the
next live sample. Each complete matching record appeared once.

The guest workspaces, source patch, kernel pins and logs are retained in
`~/.local/state/vinix/section18-journal-replay.iSkFrX/proof`. The verified
`proof.inventory.json` beside it has SHA-256
`30d03cbd340bbc3bc725a3870ca884bac5b3eefc6fa4cf8353195c2d952f0696`.

### Retained journal tail qualification

Revision `c316ea6ef` passed on native AArch64 macOS. The compiled command,
run as an ordinary account, returned the exact two retained records selected
across the rotated and active files. It applied boot, uptime, component and
kind filters before taking the tail, preserved journal order with decreasing
uptime, and denied access to the root-owned system scope.

All 13 native manual-free journal tests and the four diagnostics test files
passed. The journal fixture checked invalid and interrupted rows, limits,
and 100 repeated tail reads under heap accounting.

The executable, source patch, test logs and tool identity are retained in
`~/.local/state/vinix/section18-journal-tail.KoOa0B`. The verified sibling
`.inventory.json` has SHA-256
`18deb1025dfd41e6da10c5686730635c233498b510808c5b195233beaf89affb`.

The x86-64 TCG `diagnostics` scenario passed with the retained `14021c7db`
kernel. It compared the system tail with the final four records from `show`
across both retained files, then verified session filtering and system-scope
refusal as UID 1000. QEMU recorded a guest-initiated shutdown.

The runner used checkout `f4d899948` with the event declarations from
`f324c62f0` and the in-progress `ssh-check` registration. The source hashes,
local patches, generated and linked guest programs, input pins and logs are
in `~/.local/state/vinix/section18-journal-tail-x86.slWbmi`. The verified
sibling `.inventory.json` has SHA-256
`0bbaa1a5533e551e9eac7b9107fa837f445dd37c667c7ea3581a77ab0dbd6885`.

### Administrative journal tail qualification

Revision `fd618d0c2` passed the native administrator CLI test and four
manual-free diagnostics test files. The AArch64 HVF and x86-64 TCG guests
used the retained `14021c7db` kernels. Root's alias matched the last four
system records across both retained files. UID 1000 received its own
session record, and the alias refused out-of-range counts and a scope
override. The administrator help listed `diagnostics tail N`.

Both guests shut down from inside the guest. The x86-64 replay used the
committed Limine provenance helper with a `TMPDIR` containing a space.
The source patches, full guest workspaces, input pins and logs are in
`~/.local/state/vinix/section18-admin-tail-qualification.n07noD`.
The verified sibling `.inventory.json` has SHA-256
`7718f06ca94a66cdfdb7f40e887e71ce8dff27550b0e5ec2d815581fe9054599`.

### Retained boot inventory qualification

Revision `fb8116544` passed all 15 native manual-free journal cases and the
four diagnostics CLI test files. The journal fixture combined interleaved
UUIDs across both files, counted valid untagged rows, and skipped malformed
and interrupted rows. A 100-read heap check matched the parser baseline
with 24 distinct boot IDs in each snapshot.

The `diagnostics` scenario passed on AArch64 HVF and x86-64 TCG using the
retained `14021c7db` kernels. Both guests verified exact system and session
JSON, refusal of system scope for UID 1000 and guest-initiated shutdown.
The final x86-64 run used a 180-second deadline after an earlier 90-second
run timed out before the journal assertions under host load.

The scoped source patch, linked guest workspaces, commands and logs are in
`~/.local/state/vinix/section18-retained-boots.mbMfRH`. The verified sibling
`.inventory.json` has SHA-256
`5577530d5ee9e8db21091e3e2117227420a574355ad1d62349c31691366d554e`.

### Filtered boot inventory qualification

Revision `8aa854028` passed 15 native journal cases, including the repeated
inventory heap check, and all five diagnostics and administration CLI test
files. The journal tests covered filtered tagged and untagged counts across
rotation, combined filters and empty results.

The packaged `diagnostics` scenario passed on AArch64 HVF and x86-64 TCG
with the retained `14021c7db` kernels. Both guests checked exact counts,
the administrative help entry and the matching system and session defaults
for root and UID 1000. They refused a scope override through the alias
and denied an ordinary account's direct system read. Both guests powered
off after the assertions. The compiled diagnostic schema includes the
companion managed SSH check kinds in `concurrent-journal-schema.patch`.

The source patch, compiled guest workspaces, commands and serial and QMP
logs are in `~/.local/state/vinix/section18-filtered-boots.Z0UBgn`. The
verified sibling `.inventory.json` has SHA-256
`56684910bbcb1e41824233150f8d42e59c576ab6339ae6fb0f53dd7f6512b397`.

### Component-filtered export qualification

Revision `47ea30f47` passed six native diagnostics and administration test
files and 15 heap-tracked journal cases. The CLI checks covered missing,
duplicate and invalid component arguments and the help entry.

AArch64 HVF and x86-64 TCG passed the diagnostics scenario with the
retained `14021c7db` kernels. The fixture selected an exact component
alongside kind, boot and inclusive uptime filters, and verified exact
version 1 counts across active and rotated records. UID 1000 exported its
session counts and was refused system scope. The JSON omitted component
names and other private fields, including when the selection was empty.

The source patch, companion journal event schema, kernel pins, guest
workspaces and logs are in `~/.local/state/vinix/section18-component-export.fV3iM1`.
The verified sibling `.inventory.json` has SHA-256
`38e16b92e2801254df08b0c49473b2757bce293f595cde0644bedd830c0c2e89`.

### Recent journal export qualification

Revision `9c09071a6` passed the six native diagnostics and administrator
test files and 15 manual-free journal checks. The heap-tracked fixture
compared 100 bounded exports with 100 tail reads over the same records and
found no additional retained allocations. The functional checks passed with
address and undefined-behavior sanitizers, and the native CLI tail regression
passed.

The diagnostics scenario passed on AArch64 HVF and x86-64 TCG with kernels
from `14021c7db`. Root's export counted across both retained files and applied
filters before its count cap. UID 1000 could export its session and was
refused system scope. The fixture checked exact version 1 count-only output,
discoverability of `export-last N`, and refusal of invalid counts and scope
overrides.

The archive matched the retained workspace, including the source patch,
native test binaries, kernel pins and both guest workspaces. It is
`~/.local/state/vinix/section18-diagnostics-export-last.bksvfP.tar.gz` with
SHA-256 `49a5e9707745e160142bb00527237c003dadbd694a7eb9f858d7e36b9af36dd7`.

### Previous-boot selection qualification

Revision `7177f001a` passed six diagnostics and administrator test files,
the standalone native tail regression, and 18 journal tests with manual
heap tracking. The journal tests passed address and undefined-behavior
sanitizers. They checked that selection follows journal order when recorded
wall time goes backward, skips untagged and incomplete records, and keeps the
original snapshot when the journal is appended to and rotated. Repeated scans
and tails stayed at the existing parser's allocation baseline for the same
number of decoded records.

The diagnostics scenario passed on AArch64 HVF and x86-64 TCG with the
retained `14021c7db` kernels. The fixtures seeded earlier tagged records and
verified exact `show` and `tail` output, count-only `export` with and without
`--last`, inclusive uptime filtering, and the error when the caller has no
previous boot in their journal. Root and UID 1000 read their own scopes, and
UID 1000 was denied system scope. The x86-64 run used an extended deadline
under host load.

The archive matched the retained source patch, native test output, kernel
pins and both guest workspaces. It is
`~/.local/state/vinix/section18-diagnostics-previous-boot.4AkeqT.tar.gz`
with SHA-256 `408ccc59a389e7d06bd7acfb6ffdf169808a4a8f5514624e7c7f733db60d15ba`.

### Boot comparison qualification

Revision `66b11d031` passed six native diagnostics and journal test files
and all 21 journal cases in the manual-free and sanitizer runs. The native
fixture checked that both counts remained tied to the original journal
snapshot after an append and rotation. One hundred comparisons decoded the
same records as the baseline scan without extra retained allocations.

The diagnostics scenario passed on AArch64 HVF and x86-64 TCG with the
retained `14021c7db` kernels. Root compared the system journal, and UID 1000
compared its session journal and was denied system scope. Both runs checked
signed deltas in both comparison orders, exact kind and component filters,
and empty results when both boots were retained. An absent boot returned an
error without printing its identifier. Successful reports contained only
the schema version, event kind, and counts.

The archive matched the retained workspace, including the source patch,
kernel pins, native test logs, and both guest workspaces. It is
`~/.local/state/vinix/section18-boot-comparison.w9nfA9.tar.gz`
with SHA-256 `718ce67abd98a56bc313ac20875882f600f74bb17eeee25c7dc0cc27729538b2`.

### Boot comparison uptime qualification

Revision `55ce1a18f` passed eight native test files and 21 journal cases
under both heap tracking and AddressSanitizer and UndefinedBehaviorSanitizer.
Native checks covered one-sided and inclusive bounds on both boots, an empty
interval, reversed bounds, and repeated reads against the parser allocation
baseline.

The stock diagnostics scenario passed on AArch64 HVF and x86-64 TCG using
retained `14021c7db` kernels. Both guests verified exact boundary matches,
empty counts outside the window, system journal access for root and session
journal access for UID 1000. The admin command matched direct output for
each caller and refused a scope override. The guest builds also included
the screen-sharing stop event identifiers.

The source patch, guest workspaces, hashes, and native logs matched the
private archive `~/.local/state/vinix/section18-boot-compare-uptime.UOeBLz.tar.gz`.
Its SHA-256 is `c04cfa1d315307949ca148cfa950cd1c1a2c8824ff884450e13eabc30735115c`.

### Automatic boot comparison qualification

Revision `4cdb13fe5` passed six native diagnostics and journal test files and
all 21 journal cases under both manual-free heap tracking and AddressSanitizer
and UndefinedBehaviorSanitizer. The native fixture appended and rotated the
journal after opening its snapshot. Automatic selection still used the original
boot and count records. One hundred automatic comparisons retained no more
memory than the equivalent parser work. The heap fixture checks fields directly
to avoid counting an array allocation from the test assertion itself.

The full diagnostics scenario passed on AArch64 HVF and x86-64 TCG with the
retained `14021c7db` kernels. Root used the system journal and UID 1000 used
its private session journal. The automatic and explicit UUID reports matched
byte for byte. Both guests checked inclusive uptime bounds, empty filtered
results, refusal when no previous boot was retained and denial of system scope
for the ordinary account. The report contains only the schema version, event
kinds and counts.

The private archive `~/.local/state/vinix/section18-boot-compare-current.JJIO5Z.tar.gz`
matched the source patch, input pins, native logs and guest workspaces. Its
SHA-256 is `9c757590e2605b0a998b7297ff1b574ab352d5d7a3ce2385b9226e6e1434e21c`.

### Journal retention report qualification

Revision `747fcdbb5` passed all eight native test files. The journal suite
passed under AddressSanitizer and UndefinedBehaviorSanitizer, and the
heap-tracked run passed 24 cases. A hundred retention reports kept no more
memory than the equivalent record scan. The native snapshot test appended
and rotated the journal after opening its files and verified that the
original byte bounds still applied.

The focused retention and standard diagnostics scenarios both passed in
AArch64 HVF and x86-64 TCG guests with the retained `14021c7db` kernels. Root
and UID 1000 got different counts from their default journals, with matching
admin and direct output. The fixture distinguished absent files, valid
records, ignored complete lines and incomplete tail bytes. UID 1000 was
denied system scope, and the administrative command refused a scope override.
The guest binaries also carried the immediate IPv4 event identifiers from
the concurrent qualification work.

The complete verified archive contains the source patch, kernel and tool
pins, native logs and both guest workspaces. It is
`~/.local/state/vinix/section18-journal-retention.prB96a.tar.gz`, SHA-256
`681bca3de3f6547f8a4856ed0d963dfdb04f1b480c83f7125d78ec42a9becb36`.

### Recorded boot probe qualification

Revision `90da8c2e7` passed six native diagnostics and journal test files
and two administrator CLI test files. All 26 journal cases passed under
AddressSanitizer and UndefinedBehaviorSanitizer and in a separate
manual-free heap run. One hundred repeated boot status reports retained
no more memory than the equivalent journal scan.

The existing diagnostics scenario exercised the real boot helper against
the console graphics-mode transition on AArch64 and x86-64 with pinned
`14021c7db` kernels. The dedicated boot status scenario also passed on both
architectures. It verified current and retained boot selection, late
first-frame reporting, reset after a new start, and exact JSON. The
administrator alias agreed byte for byte and denied UID 1000.
An x86-64 fixture replay moved to a larger APFS volume after running out
of ISO assembly scratch.

The complete retained workspaces were independently verified after copying
both archives to `~/.local/state/vinix/section18-boot-status.KLCVIJ`.

| Archive | SHA-256 |
| --- | --- |
| `first-frame.tar.gz` | `00f3176c612c376c55ae584b3839a319a61901ca06581698b28fdd0539a73d57` |
| `retained-boot.tar.gz` | `1e2b2ffe4e3c6dd26000e5b794a2a8fc2b9948599da4d6a5f19f77f2fdbbcb43` |

### Boot probe comparison qualification

Revision `cc7cb770c` passed 17 native test files, three focused files with
AddressSanitizer and UndefinedBehaviorSanitizer, and all 30 journal cases
in the manual-free heap run. One hundred comparisons retained no more memory
than the equivalent journal scans. A frozen fixture preserved both outcomes
and the previous-boot selection after an append and rotation.

The `boot-status` fixture passed with kernel revision `14021c7db` on AArch64
HVF in 5.9 seconds and x86-64 TCG in 27.1 seconds. It seeded retained probe
records and checked matching direct and administrative JSON, timing fields,
a missing prior boot, duplicate selection, and refusal of UID 1000. A first
frame in both boots produced the expected negative timing difference.

The archive contains the source patch, native and guest logs, staged binaries
and pinned kernels. Guest assembly used a case-sensitive RAM disk and the
runner discarded successful boot images. The archive at
`~/.local/state/vinix/section18-boot-status-comparison.z9ly77/boot-status-comparison.tar.gz`
passed complete byte and metadata verification. Its SHA-256 is
`7ab14c1993164b5dd3e658ee57fbfd8baf74b12d66c9e30859a8c0cca0017f22`.

### Boot probe history qualification

Revision `6df683711` passed 17 native test files, three focused files with
AddressSanitizer and UndefinedBehaviorSanitizer, and all 32 journal cases
in the manual-free heap run. One hundred history reads retained no more
memory than the equivalent journal scans. The snapshot fixture checked
append and rotation, untagged and incomplete records, boot order and a
boot without any retained probe events.

The `boot-status` fixture with kernel revision `14021c7db` passed on
AArch64 HVF in 5.8 seconds and x86-64 TCG in 37.0 seconds. It seeded retained
probe events, checked an empty journal and result bounds, compared direct
and administrative JSON, and denied access to an ordinary account.

The archive contains the source patch, native and guest logs, staged programs
and pinned kernels. It is stored at
`~/.local/state/vinix/section18-boot-status-history.NZcCtJ/boot-status-history.tar.gz`.
The restored archive matched every path, byte, type, mode and link target
when extraction preserved permissions with `tar -p`. A default extraction
lost the sticky bits on both guest `/tmp` staging directories, which the
restoration checker rejected. The archive SHA-256 is
`a8729a4e1cc329c9331ee42984a3c6662a12eaa2438b4c612903551522d3372a`.

### Boot outcome count export qualification

Revision `10cb186ac` passed all 21 native test files, the three focused
sanitizer files, and all 33 journal cases with heap tracking. A hundred
repeated count reports retained no more heap than the journal scan
baseline. The native fixture covered all five outcomes, and it checked
counts against a snapshot held across append and rotation.

The packaged `boot-status` fixture passed in 7.1 seconds on AArch64 HVF and
40.2 seconds on x86-64 TCG with pinned `14021c7db` kernels. Both command
paths reported exact counts for an empty journal, an earlier timeout and a
late first frame, and a newer attempt. Both refused invalid limits and scope
selectors, and UID 1000 got empty stdout for both commands.

The complete evidence inventory matched a fresh extraction of
`~/.local/state/vinix/section18-boot-outcome-counts.RaU6R6/boot-outcome-counts.tar.gz`.
The archive SHA-256 is
`76e446f395cdd617ebe854f3f540eb83b9b5569882bcb9135574db7b286fded6`.

### Count-only task observation qualification

Revision `fc1b87cb9` passed all four native diagnostics test files.
All eight inspection cases also passed with AddressSanitizer and
UndefinedBehaviorSanitizer under manual allocation. The count and format
checks covered interrupted runs, a sleeping sample without a syscall, and
suppression of per-task fields in the JSON.

The `process-diagnostics` scenario passed using the pinned `14021c7db`
kernels on AArch64 HVF in 14.0 seconds and x86-64 TCG in 49.1 seconds.
The fixtures checked a sleeping process and thread, a stopped process,
foreign-task denial and an empty standard output after dumpability was
revoked during collection. The original inspection, stack and failure
tests also passed. The x86-64 replay used a larger APFS scratch volume
after the first ISO build failed.

The complete retained workspaces, native logs and inputs were checked after
copying the archive to
`~/.local/state/vinix/section18-observe-summary.337jAw/observe-summary.tar.gz`.
Its SHA-256 is
`6034b89eac6897eb50637311b62b0004515cf4b3b3ec880b5a07e37434bbc2d4`.

The administrative alias in `a460c2402` passed both native CLI test files
and the same guest scenario on AArch64 in 12.9 seconds and x86-64 in 43.2
seconds. Both guests verified help, a summary of the caller's blocked
process and denial for a foreign process. The verified replay archive is
`~/.local/state/vinix/section18-observe-summary.337jAw/admin-alias.tar.gz`.
Its SHA-256 is
`a2bb2baa8a0a884dff3b51a6e27bf2276b52167bdc5ee72905716216ae5a6d67`.

### Count-only thread group observation qualification

Revision `1c3b1b784` passed all 17 native diagnostics and administrative
CLI test files. The three focused thread cases also passed with
AddressSanitizer and UndefinedBehaviorSanitizer and manual allocation. They
covered directory bounds, duration and arity, independent sleeping runs,
and a reset after a sample without a known syscall.

The full `process-diagnostics` scenario passed from the detached revision
with pinned `14021c7db` kernels on AArch64 HVF in 25.5 seconds and x86-64
TCG in 60.8 seconds. The guests verified the exact count-only schema and
the repeated wait of a worker blocked in `read` through the direct and
administrative paths. Both withheld standard output after the worker
exited or the target disabled dumpability during the interval. They
refused a foreign process and a same-procfs bind over a worker's syscall
file. The single-task observation and thread inventory regressions passed
in the same runs.

The source patch, native and guest logs, guest build workspaces, and kernel
pins are in
`~/.local/state/vinix/section18-thread-observation.5hJ3rS/thread-observation.tar.gz`.
The archive and a fresh restoration matched the complete byte and metadata
inventory. Archive SHA-256 is
`c332f9feef2c882854a6a1471ef958386c51e5257e35c23cee7303603c52d6a4`.

### Live memory report qualification

Revision `2594fe630` passed all seven native diagnostics and administrative
CLI test files. All three focused memory cases passed with AddressSanitizer
and UndefinedBehaviorSanitizer under manual allocation. The native executable
also returned status 1 with empty standard output when procfs was unavailable.

The `memory-report` scenario passed with the pinned `14021c7db` kernels on
AArch64 HVF in 6.3 seconds and x86-64 TCG in 45.8 seconds. Both guests ran the
packaged commands as root and UID 1000, compared the report with live
`/proc/meminfo`, and checked help and refusal of an alternate path. Guest
swap counters were zero. The native fixture checked nonzero swap and
compression counters, event counts, and malformed snapshots.

The complete guest workspaces and native logs were checked against the
durable archive at
`~/.local/state/vinix/section18-memory-report.hIDo7t/memory-report.tar.gz`.
Its SHA-256 is
`6d78aa033972da0ed2aab1f4627285a9de6850c7447efc28530d02c4357d86cb`.

### Count-only timeline qualification

Revision `6c8893ff4` passed seven native journal and CLI test files. All 28
journal cases also passed with manual allocation and heap tracking. The
repeated-read case released 100 reports with no additional retained bytes
beyond the existing parser baseline.

The `journal-timeline` guest passed on AArch64 HVF in 7.3 seconds and
x86-64 TCG in 70.3 seconds using the pinned `14021c7db` kernels. Both guests
checked bucket boundaries, an empty interval, current and retained boot
selection, exact count-only JSON, and denial of system journal access to
an ordinary account. The broader `diagnostics` regression scenario also
passed on both architectures.

The verified archive retains the native logs and successful guest workspaces
from the runner's `--failures-only` mode, which omits regenerated boot media.
It is `~/.local/state/vinix/section18-journal-timeline.sec6x6/journal-timeline.tar.gz`
with SHA-256 `8a2bd170e3d17d888d29b6cc49684508ea94ba41484a89c73b9d691c03ec7ec4`.

### Timeline comparison qualification

Revision `a4300fb6e` passed 17 native test files. The focused journal and
CLI parser files also passed with AddressSanitizer and UndefinedBehaviorSanitizer.
All 28 manually allocated journal cases passed with heap tracking. The journal
released 100 comparison reports with 128 buckets each without retaining bytes
beyond the parser baseline. Both counts used the original snapshot after a
concurrent append and rotation.

The `journal-timeline` and broader `diagnostics` scenarios passed on AArch64
HVF and x86-64 TCG with the retained `14021c7db` kernels. Both guests checked
explicit and automatic boot pairs, positive and negative changes, empty
buckets, the administrator wrappers, and ordinary-account scope enforcement.
The focused guest replay used a shorter state path to fit the QEMU Unix socket.

The complete source patch, kernel inputs, native logs and guest workspaces
matched `~/.local/state/vinix/section18-compare-timelines.mhYZDr/compare-timelines.tar.gz`
by content and metadata. Its SHA-256 is
`7132ae45417078b1f9446636501c5f6b47094dd289d09d0f590a00d1e2e50155`.

### Live CPU utilization qualification

Revision `b7c99a218` passed all nine native diagnostics, administrative CLI,
and activity history test files. The four CPU cases passed under
AddressSanitizer and UndefinedBehaviorSanitizer with manual allocation.
The three activity history collector cases also passed with heap tracking.

The packaged `cpu-report` scenario passed on AArch64 HVF in 11.6 seconds
and x86-64 TCG in 61.6 seconds using the pinned `14021c7db` kernels. Both
guests measured a worker pinned to CPU 0 through the direct and admin
commands as root and as UID 1000. They matched the reported CPU IDs to
`/proc/stat` and checked invalid arguments. Both guests also passed the
memory report with the shared bounded procfs reader. The physical M1 SSH
attempt timed out before login.

The verified evidence is in
`~/.local/state/vinix/section18-cpu-report.dqoL59/cpu-report.tar.gz`.
Its SHA-256 is
`468f7386c62282da4d1a5ce775de01d37e8059d7b75fb59bb490d7af0b154496`.
The archive retains the native logs and guest workspaces from the runner's
`--failures-only` mode. The activity history heap replay is in the sibling
`collector-heap.log` with its checksum receipt. The physical reachability
result is in `physical-probe.log`.

### Per-process I/O qualification

Revision `14a63954f` passed all nine native diagnostics and administrative
CLI test files. All three focused cases passed under AddressSanitizer and
UndefinedBehaviorSanitizer with manual allocation.

The `process-diagnostics` scenario passed with the pinned `14021c7db` kernels
on AArch64 HVF in 21.4 seconds and x86-64 TCG in 193.4 seconds. Root and UID
1000 matched all eight counters to procfs. A regular-file workload produced
nonzero logical bytes. Both guests covered zero network bytes, foreign UID
denial, loss of dumpability, exited processes, malformed arguments, and the
existing journal export and task observation assertions. The final replays
used the exact binaries staged by the standard runner and recompiled the
guest fixture at `-O0` in a shorter state path.

The physical M1 ran the same AArch64 diagnostics binary over pinned SSH as
UID 1000. All eight counters matched raw reads before and after the JSON
report. The worker's logical writes matched the fixture's 18-byte payload.
The foreign PID 1 check returned status 1 with empty standard output. The
worker and the private remote staging directory were removed.

The source patch, native logs and complete final guest and physical proof were
checked against
`~/.local/state/vinix/section18-process-io.NnNhaI/process-io.tar.gz`.
Its SHA-256 is
`3abad1322e9c1b386cef30c4dd2b03703eecdc2bbaeeda031859c1a4013ee61d`.

### Per-process I/O interval qualification

Revision `8cae9b70c` passed all nine native diagnostics and administrative
CLI test files. The six focused process I/O cases also passed under
AddressSanitizer and UndefinedBehaviorSanitizer with manual allocation.
They cover exact integer deltas, optional counters, backwards counters,
changed process identity and invalid intervals.

The `process-diagnostics` scenario passed on AArch64 HVF in 20.2 seconds
and x86-64 TCG in 74.4 seconds using the pinned `14021c7db` kernels. A
blocked UID 1000 worker read and wrote a regular file after the first
sample. The fixture matched all eight changes to procfs, then sampled the
idle worker through `vinix-admin`. Dropping dumpability between
samples produced an error with empty standard output.

The physical M1 ran the same AArch64 diagnostics binary over pinned SSH
as UID 1000. Its four-second sample matched all eight procfs differences,
including 21 logical read and write bytes. Inspecting PID 1 left standard
output empty and returned an error. The private test directory was removed.

The source patch, native logs and complete guest and physical proof matched
the retained inventory in
`~/.local/state/vinix/section18-process-io-interval.U1EgQP/process-io-interval.tar.gz`.
Its SHA-256 is
`ddff34894f7e08d3a50f3f3dc9bab03fe7521eed6b37e4c375ae3ebe7885e2ec`.

### System I/O interval qualification

Revision `a8c833156` passed all ten native diagnostics and administrative
CLI test files. The four focused cases passed under AddressSanitizer and
UndefinedBehaviorSanitizer with manual allocation. They checked bounded
parsing, zero-byte changes, counter overflow and backwards readings.

The pinned `14021c7db` kernels passed the system I/O fixture in 11.8 seconds
on AArch64 HVF and 30.8 seconds on x86-64 TCG. The root workload read and
wrote an aligned 4 KiB block on a private VirtIO or ATA fixture disk. Both
root and UID 1000 sent and received a 256-byte UDP loopback payload during
the sampling interval. The results accounted for that work and fell within
the surrounding raw `/proc/activity_io` deltas. Both guests refused a path
override and an invalid duration.

The physical M1 ran the same AArch64 diagnostics binary over pinned SSH as
UID 1000. The quiet two-second sample reported zero bytes and fit the raw
procfs bounds. The path-override attempt returned status 1 with empty
standard output. The private remote staging directory was removed.

The source patch, native logs, complete guest workspaces and physical
transcript were checked against
`~/.local/state/vinix/section18-system-io.1k6Pq0/system-io.tar.gz`.
Its SHA-256 is
`c0baab7a904288e5c454b3816adc87ffb60fbf9867538d21b2f64976085bc70b`.

### Final process exit counters qualification

Revision `690d32c74` passed all 11 native diagnostics and administrative
CLI test files. The two new cases also passed under AddressSanitizer and
UndefinedBehaviorSanitizer with manual allocation. They covered exact
64-bit serialization, zero and unavailable GPU time, valid process exit
statuses, and invalid records and arguments.

With the pinned `14021c7db` kernels, the new scenario passed on AArch64
HVF in 6.1 seconds and x86-64 TCG in 30.3 seconds. The direct root command
and the UID 1000 administrative CLI matched the retained kernel records.
The ordinary account saw a successful worker with exactly 256 loopback
bytes sent and received, a nonzero exit, and a signal death in order.
Both guests verified that the caller could not see foreign or non-dumpable
exits or override the data path or caller scope. The existing
`process-diagnostics` regression scenario also passed on both guests.

The source patch, native logs, pinned kernels and full guest workspaces
are in `~/.local/state/vinix/section18-process-exit-counters.YWg2S1/process-exit-counters.tar.gz`.
The archive passed complete byte and metadata comparison. Its SHA-256 is
`f0c1b80418808be7028167f8a6a564ca1bb9ddf7198309807b8585b3c12b71a3`.

### Aggregate process exit qualification

Revision `1351d8488` passed all 12 native diagnostics and administrative
CLI test files. The three new cases passed under AddressSanitizer and
UndefinedBehaviorSanitizer with manual allocation. The cases covered
inclusive bounds, invalid records and arguments, empty results, GPU
coverage and 64-bit counter overflow.

With the pinned `14021c7db` kernels, the `process-exit-report` scenario
passed on AArch64 HVF in 5.8 seconds and x86-64 TCG in 26.6 seconds. The
direct root command and the UID 1000 administrative CLI matched the
aggregate counts and resource totals from the caller's retained records.
An inclusive one-millisecond window isolated a successful worker with
256 loopback bytes sent and received. Both guests rejected path and scope
overrides and passed the existing `process-diagnostics` scenario.

The source patch, native logs, pinned kernels and full guest workspaces
are in `~/.local/state/vinix/section18-process-exit-totals.29S4Ge/process-exit-totals.tar.gz`.
The archive passed complete byte and metadata comparison. Its SHA-256 is
`f557e1b8566083d71b1f72068b7a85719136edec49d19cb1537168cb998370b6`.

### Process resource group qualification

Revision `d679c5e4f` passed all 13 native diagnostics and administrative
CLI test files. The three new cases passed under AddressSanitizer and
UndefinedBehaviorSanitizer with manual allocation. They covered cgroup
identity parsing, malformed and escaped paths, count validation, and
device or inode mismatch.

With the pinned `14021c7db` kernels, `process-group-report` passed on
AArch64 HVF in 5.6 seconds and x86-64 TCG in 25.5 seconds. The fixture
mounted cgroup2 at a path containing a space. Root and UID 1000 read one
direct and two subtree processes, the configured CPU quota, and the task
limit. Both guests refused a foreign PID under UID 1000. A bind-mounted
CPU quota was omitted from the otherwise valid report, and a substitute
count file prevented the report entirely. `process-diagnostics` also
passed on both guests.

The source patch, native logs, pinned kernels and full guest workspaces
are in `~/.local/state/vinix/section18-process-group-report.m9Xznk/process-group-report.tar.gz`.
The archive passed complete byte and metadata comparison. Its SHA-256 is
`eeff4d47c9462cb9621ad714309d125840305123229356d2a072879651e3e128`.

### Process resource group interval qualification

Revision `9239cda8c` passed all 14 native diagnostics and administrative
CLI test files. The three new cases passed under AddressSanitizer and
UndefinedBehaviorSanitizer with manual allocation. The tests covered
exact counter deltas, unavailable counters, rollback, identity changes,
and invalid clocks and arguments.

With the pinned `14021c7db` kernels, the interval scenario passed on
AArch64 HVF in 11.6 seconds and x86-64 TCG in 30.9 seconds. The fixture
started a worker in a descendant cgroup after the sampler went to sleep.
The parent group reported CPU activity and exactly 4 KiB of physical disk
reads and writes. The UID 1000 administrative command reported an idle
interval and refused an uninspectable PID. Moving the target to another
cgroup between readings left standard output empty. The single-snapshot
group and system-wide I/O scenarios also passed on both guests.

The source patch, native logs, pinned kernels and full guest workspaces
are in `~/.local/state/vinix/section18-process-group-interval.Tk4Lr6/process-group-interval.tar.gz`.
The archive passed complete byte and metadata comparison. Its SHA-256 is
`719eefefdc22718421bc07edd6b2ec659f14aad2f9b42b6d221fa547b723a00c`.

### Process group pressure event qualification

Revision `53290534d` passed all 15 diagnostics and administrative CLI test
files. The four focused interval cases also passed with AddressSanitizer
and UndefinedBehaviorSanitizer and manual allocation. The tests covered
verified zeroes, partial and missing readings, exact deltas, and counter
rollback before output.

Both `process-group-report` and `process-group-interval` passed from the
detached revision against the pinned `14021c7db` kernels. AArch64 HVF took
5.7 and 11.6 seconds, and x86-64 TCG took 28.0 and 31.8 seconds. The guest
fixture charged memory above a parent group's `memory.high` from a child
group and matched the interval count to the cumulative snapshots. It
checked verified idle zeroes as UID 1000, refusal for a foreign process,
omission after pressure-file substitution, and no output after a group move.
The x86-64 replay used APFS for the sparse GPT template after ISO assembly
ran out of space on HFS+ scratch.

The archive contains the source patch, native and guest evidence, and kernel
pins. Both the archive and a fresh restoration matched the complete byte and
metadata inventory. The x86-64 runner retained the build workspace and
serial logs. It removed successful boot images under `--failures-only`.
The archive is
`~/.local/state/vinix/section18-group-pressure-events.D3zxgC/group-pressure-events.tar.gz`
with SHA-256 `de879a7e963e49b28771259e0ef019d39d3bec2d32498baee1de159ed0ed6abf`.

### Process group pressure wait qualification

Revision `85e5cd448` passed all 19 native resource group, diagnostics and
administrative CLI test files. Two focused CLI cases and seven pressure
and memory reader cases also passed with AddressSanitizer and
UndefinedBehaviorSanitizer under manual allocation.

The pinned `14021c7db` kernels passed the `process-group-pressure`
scenario on AArch64 HVF in 10.3 seconds and x86-64 TCG in 33.7 seconds.
Both guests acknowledged the initial generation and woke on a changed
task quota. UID 1000 observed an idle timeout and could only inspect an
eligible process. The command withheld output after a target moved cgroup
and refused a same-device bind over `resource.pressure`. The existing
single-snapshot and interval cgroup scenarios passed on both guests.

The source patch, native logs, pinned kernels and full guest workspaces are
in `~/.local/state/vinix/section18-process-group-pressure.TjWeuq/process-group-pressure.tar.gz`.
The archive passed complete byte and metadata comparison. Its SHA-256 is
`978fd155665e5ce41943fb2b78853b0fab746cbfb40ba68efc4afac9ec70a92d`.

### Process group pressure observation qualification

Revision `d69a73a4c` passed 19 native diagnostics and administrative CLI
test files. The focused pressure and CLI files passed with AddressSanitizer
and UndefinedBehaviorSanitizer. The native diagnostics executable also
built with `-gc none -manualfree`.

With the pinned `14021c7db` kernels, the pressure scenario passed on
AArch64 HVF in 17.7 seconds and x86-64 TCG in 38.7 seconds. Both guests
recorded two ordered quota changes up to the requested limit and returned
one observed change at the deadline when the second did not arrive. They
withheld output after a cgroup move or a same-device pressure-file
substitution. The administrative observer reported an idle interval for
UID 1000 and denied that account access to a foreign process. The single
pressure wait and process group report also passed on both guests.

The source patch, native logs, pinned kernels and full guest workspaces are
in `~/.local/state/vinix/section18-pressure-observation.toNAy9/pressure-observation.tar.gz`.
The archive passed complete byte and metadata comparison. Its SHA-256 is
`b08b16b01fb581026cf520ae56da02d800e7cfdf9267a8f31445b2e4427b9fc3`.

### Process group pressure filter qualification

Revision `89afabc33` passed 19 native test files and two focused files under
AddressSanitizer and UndefinedBehaviorSanitizer. The tests checked all five
filters and the existing unfiltered JSON. The standalone diagnostics executable
also built with `-gc none -manualfree`.

The pressure scenario passed with kernel revision `14021c7db` on AArch64 HVF
in 23.8 seconds and x86-64 TCG in 44.8 seconds. In each guest the memory
filter ignored a task quota update and returned the later memory threshold.
The CPU filter ignored both changes and reached its deadline with no updates.
UID 1000 could use the task filter through `vinix-admin` for its own process
and was denied access to a foreign process. The unfiltered pressure commands
and the process group report also passed on both architectures.

The source patch, logs, pinned kernels and full guest workspaces are in
`~/.local/state/vinix/section18-pressure-filter.XfWgm4/pressure-filter.tar.gz`.
Byte and metadata comparison passed. The archive SHA-256 is
`1971a712d21b70bad4f1e5f80471d0475175aa90ef3f90e4f9843070ffd2a79c`.

### Process group pressure count export qualification

Revision `69b2a23be` passed the focused native diagnostics and admin CLI
tests, including AddressSanitizer and UndefinedBehaviorSanitizer runs.
The diagnostics executable also built with `-gc none -manualfree`.

With pinned `14021c7db` kernels, the pressure scenario passed on AArch64 HVF
in 25.0 seconds and x86-64 TCG in 60.0 seconds. Both guests verified the
exact count-only JSON, updates returned at the deadline and update limit,
and the same-UID `vinix-admin` command. A foreign target, a cgroup move or a
same-device pressure-file substitution withheld the report. The x86-64 run
used APFS scratch after the first ISO assembly exhausted its output space.

The complete evidence inventory matched a fresh extraction of
`~/.local/state/vinix/section18-pressure-counts.d5WBTH/pressure-counts.tar.gz`.
The archive SHA-256 is
`8637910cbf4980dd65934100377f1f9c4b5e6d2aa9169485c7088d245c2059dc`.
