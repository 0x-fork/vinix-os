# Activity Monitor process controls

The standalone guest checks process-wide suspend/resume with three busy threads
and one blocked sibling, blocked SIGCONT, repeated stop/continue notifications
from wait4 and waitid, killing a stopped process, nice, graceful SIGTERM cleanup,
and unprivileged signal/priority errors. Concurrent waiters verify that one reaps
and the other receives ECHILD; a 40-child test checks that every child can wake a
blocking wait. Every target is a child created by the test.

Build the desired kernel architecture first, then boot its regression:

```sh
tests/activity-monitor/run --repo /Users/alex/code/vinix --kernel /tmp/worktree/kernel --arch aarch64
tests/activity-monitor/run --repo /Users/alex/code/vinix --kernel /tmp/worktree/kernel --arch x86_64
```

`--repo` supplies the existing boot dependencies and userland sysroot; `--kernel`
supplies the already built isolated kernel. The desktop's owned-child action
tests are in `desktop/tools/tests/activity_controls_test.v`.

`process_tables.v` is a standalone QEMU guest init for the process snapshot
ABI. It checks both live device layouts and reads the extended snapshot 200 times
to verify the process identity, CPU time, thread count and unavailable GPU
marker. It also checks that both devices report the same resident set size as
`/proc/self/stat` when the same file pages are mapped twice. Use a QEMU guest
without native AGX accounting. It also reads final usage after reaping a child
that slept repeatedly, checks that an unprivileged reader cannot see another
account's record, and fills the fixed exit ring to verify eviction.

```sh
v -path '@vlib|@vmodules|tests/hardware-platform' run tests/activity-monitor/process-tables/run.v \
    --arch aarch64 --kernel /path/to/vinix --state-dir /path/to/new-state
```

Use `--arch x86_64` and a matching kernel for the other target. The controller
stops the guest after the RSS, exit accounting, and unavailable GPU checks pass.

## Inspector history

Select a process and open its inspector's **History** tab. The tab shows
the unified cgroup path when present and the most recent 60 samples held by
the open inspector. The time rows show cumulative CPU and GPU seconds.
Memory is resident bytes, and network totals are INET payload bytes. Event
wakeups count completed waits that entered the scheduler through the native
event wait path, including timer and signal returns. They exclude immediate
reads, scheduler preemption, and the number of physical CPU wakeups. The GPU
counter is available on backends that publish per-process engine time.

**Resident memory change** shows how many resident bytes the process gained
or released since its previous verified live sample. It shows `0 B` when the
verified value is steady. A missed sample, paused refresh or accounting
identity change leaves a gap. Completed changes stay visible after exit and
appear in the private **Save report** output.

History calculates rates between consecutive live observations with the
same verified accounting identity. A missed observation, paused refresh,
or conflicting timestamp leaves a gap. A stale timestamp leaves the
previously completed samples visible. Each counter can resume after two
compatible observations, and an individual reset leaves the other counters
available for that interval.

**GPU engine usage** compares completed engine time in adjacent live
process snapshots with the same verified accounting identity. An unchanged
counter displays **0%**. An unavailable reading, a counter reset, or an
ambiguous sampling interval leaves a gap. **100%** represents one engine's
worth of time over the sampling interval. Overlapping engine work or work
credited when it completes can produce a value over 100%. Verified
intervals remain visible after the process exits.

The **OOM adjustment** row shows the selected live process's
`/proc/PID/oom_score_adj` value. The kernel uses it when choosing a process
to terminate under memory pressure. Activity Monitor verifies the process
accounting ID before and after reading the file. A valid zero appears as
`0`, and missing or invalid data appears as **Not available**. The adjustment
disappears when the process exits. History samples and text reports retain
their existing fields.

History also displays **Dispatches from idle** when the kernel publishes
`idle_dispatches` in the authorized process I/O snapshot. When a CPU's
scheduler finds no eligible thread, it marks that CPU and credits its next
dispatch to the selected process. A kernel task can consume the mark, and
an idle period can pass without an instruction that enters a hardware sleep
state. The statistic describes scheduling activity. Hardware wakeups and
energy need separate measurements. AArch64's idle-stack handoff to an
already runnable thread leaves the counter alone.

Where two adjacent samples have readings for the same process, History also
shows event wakeups and idle dispatches per second. The rates use the elapsed
monotonic time between the samples. A verified unchanged counter shows zero.
A missing or decreasing counter leaves a gap for that rate, and the other
rate can still be shown if its samples are valid.

History also shows disk read and write rates from the kernel's cumulative
disk counters in `/proc/PID/io`. Each rate uses two adjacent samples with
the same verified accounting identity. An unchanged counter displays
**0 B/s**. Unavailable readings and counter resets leave a gap. The rates
cover disk traffic that the kernel attributes to the process. A cache hit
adds no disk bytes. The last live rates remain in History after the process
exits.

History shows received and sent network rates from two adjacent samples
with the same verified process identity. They measure INET payload bytes
per second, excluding protocol overhead and Unix socket traffic. A verified
unchanged counter displays **0 B/s**. An unavailable sample or decreasing
counter leaves a gap in that direction. The last live rates remain visible
in History after the process exits.

History shows minor and major page faults per second from adjacent live
samples with the same verified process identity. It uses the cumulative
`/proc/PID/stat` counters also shown in the **Memory** tab. Those counters
include the process's threads. An unchanged counter displays **0/s**.
Missing or unauthorized samples break the interval, and a decreasing counter
leaves that rate unknown. Previously verified rates remain in History after
the process exits.

History also shows cumulative user and system CPU seconds from the same
protected `/proc/PID/stat` reading. The split includes live and exited
threads from the selected process. Reaped child processes have separate
counters. Each component has 0.01-second resolution and is sampled separately
from the total CPU time shown above it. An available zero displays as `0.00 s`.
An unavailable split leaves the entry without that row. Earlier verified
splits remain in History after exit.

History also shows **User CPU usage** and **System CPU usage** from adjacent
live samples of that split with the same verified accounting identity. The
rates use elapsed monotonic time. Each is a percentage of one CPU, so work
spread across several threads can exceed 100%. An unchanged counter shows
**0%**, and a decreasing counter leaves its rate unknown. An unavailable
sample breaks the interval. Earlier rates remain visible after exit.

The process inspector's **Save report** action appends the latest History sample
times and verified rates to its private text report. Rows use the same units
and values as the History tab, including verified zeroes and any unavailable
channels in a displayed rate pair. A sample with no verified interval keeps
its timestamp. Completed intervals remain exportable after the process exits.

To share the recorded rates, select **Save rates** in the History tab. It
writes `Activity-Monitor-History-Rates.txt` in the caller's home directory
with permissions `0600`. The file contains relative sample times and the
same rate rows. It omits the PID, command, paths, absolute timestamps, and
raw diagnostics. Saving again atomically replaces the previous rates file.

`/dev/process-exits` retains the most recent 256 exits for the current boot as
versioned records. Each record holds the wait status, accounting ID, monotonic
timestamp, CPU time, completed GPU time, peak resident bytes, network bytes and
event wakeups. The device filters each read by the caller's PID namespace, MAC
domain, credentials and tracing authority. The inspector joins a final record
using the accounting ID, so PID reuse cannot attach another process's usage.
An older kernel, a denied record or an evicted record leaves the inspector's
last samples visible. GPU work retired after the process exits falls outside
the final snapshot.

### Process OOM adjustment qualification

```sh
v -path '@vlib|@vmodules|tests/hardware-platform' run tests/activity-monitor/oom-adjustment/run.v \
  --arch aarch64 --kernel /path/to/vinix --state-dir /path/to/state
```

Use `x86_64` and a matching kernel for the other target. The fixture checks a
real zero, both signed bounds, and a stable process accounting ID. A child
drops to UID 1000 and verifies the inherited adjustment under its own
accounting ID.

Revision `06ecf8b10` passed 86 native integration cases and 16 heap and
lifetime cases. The native suite checks malformed input, unavailable reads,
real zero and the signed bounds. It also checks missing, unreadable and
changed identities on the second status read. One hundred repeated
inspector frames retained zero bytes. The kernel fixture passed on AArch64
HVF and x86-64 TCG with retained kernels from `14021c7db`.

The normal Activity Monitor hook published AArch64 version
`1347628121 18475944`. An isolated guest booted the retained production
desktop baseline and installed the exact published executable with SHA-256
`90297ed3c9f56f5d510ed04a4fe3a0c55f091099e9f7d12d6219a0f580ddc4ad`.
The observer checked the installed version, ownership and mode and verified
the packaged desktop's checksum. QMP recorded guest-initiated shutdown.
[Live installation fixture](live-sync/README.md)

The source patch, kernel pins, native logs, both kernel guests and the live
installation workspace are in
`~/.local/state/vinix/section18-activity-oom-adjustment.0z6N5z.tar.gz`.
The archive matched the complete source inventory and has SHA-256
`3386eb1210b4a83a095110718bda42e2a709d318ea003ede7d8f428c3daa23fb`.

### Idle dispatch qualification

```sh
v -path '@vlib|@vmodules|tests/hardware-platform' run tests/activity-monitor/idle-dispatches/run.v \
  --arch aarch64 --kernel /path/to/vinix --state-dir /path/to/state
```

Use `x86_64` with the matching kernel for the other target. The single-CPU
guest checks idle dispatches and event returns during sleeps, ordinary
handoffs while two processes stay runnable, fresh counters after fork, and
the ordinary account's process inspection boundary.

Revision `91b32b1fe` passed on AArch64 HVF and x86-64 TCG. Each guest
counted 16 idle dispatches and 16 event returns during 16 sleeps. The 128
runnable handoffs kept the idle dispatch count steady. The kernel builds
used `f5c229b13` with the scheduler and accounting changes from the
feature. The allocation scans agreed on all 385 normalized sites,
including the 161 existing allow-list differences. The emitted dispatch
branches only consume the CPU-local marker and update a counter. The
Activity runner passed all 77 integration and 15 lifetime checks.

The complete guest workspaces, kernel builds, generated C and host results
are in `~/.local/state/vinix/section18-idle-dispatches/idle-dispatches.tar.gz`.
The archive matched the retained workspace's bytes, types, modes and links.
Its SHA-256 is
`ff50a82ae5507276efe59b34bd1e1c3e1d6abfaac81fd08d83cc32ff5e652ca0`.
The post-commit hook built the AArch64 app. Live publication used that
linked ELF after retrying the staging copy. Its SHA-256 is
`64db0c54c0d2a968900fde345970c03bfa80dcaa1eada3a6bf99001ecb91f3ad`.

### Wakeup and idle dispatch rate qualification

Revision `7f23d598d` passed 102 native integration cases and 16 lifetime
and heap cases. The rate checks covered nanosecond intervals, a verified
zero, a missing field, counter rollback, and recovery on the next valid
pair. The translated labels passed the desktop font checks. The scrollable
History fixture retained zero bytes after 100 repeated rebuilds with the
frame pool warmed.

The existing `idle-dispatches` fixture passed on AArch64 HVF and x86-64
TCG with the retained `14021c7db` kernels. Each guest reported 16 event
wakeups and 16 idle dispatches during 16 sleeps. The fixture checked
unchanged idle counts across 128 runnable handoffs and verified that an
ordinary account could read its own counters. The x86-64 replay used an
APFS volume for its sparse disk template after the initial build ran out
of host storage.

The normal hook published AArch64 version `1681114132 18548560`. An
isolated AArch64 desktop installed the published app and verified SHA-256
`69556fa5eb3328d217cb276bc7a8ace90e8a030e22db3c847ddc65c8f3ea2e75`,
version, ownership and mode. The packaged desktop checksum also matched,
and QMP recorded guest-initiated shutdown. [Live installation fixture](live-sync/README.md)

The source patch, native and guest logs, input pins and published binary
are in `~/.local/state/vinix/section18-activity-wakeup-rates.Rrh0QS/wakeup-rates.tar.gz`.
The archive and a fresh restoration matched the complete byte and metadata
inventory. The archive SHA-256 is
`6f80dbc1ee973a7ce7f8379a112c1e5740b1f11689fbe7f411c57aba9846eea2`.

### Process disk rate qualification

Revision `9763fcf50` passed 103 native integration checks and 16 heap
and lifetime checks. The cases covered elapsed time, measured zero and
sub-byte rates, independent missing or reset counters, an unverified
sample, and retained rates after exit and PID reuse. The inspector kept
zero bytes over 100 repeated rebuilds with the frame pool warmed.

The `tests/activity-monitor/process-disk-io/run.v` fixture passed on
AArch64 HVF and x86-64 TCG with kernels from `14021c7db`. On both guests
the UID 1000 worker read and wrote 4096 bytes on the disposable disk under
the same accounting ID. Its counters stayed unchanged while idle, and
the worker could not read PID 1's disk counters. The host also checked the
written bytes. The x86-64 staging disk used RAM-backed APFS.

The normal app hook published AArch64 version `2780291018 18551040`. The
isolated desktop installed the app and checked SHA-256
`74389d1fa32ae40b5bb1fc98a1f5fe25bf31e8a65a58fbc85fc115e2291fbdaa`,
ownership, mode, and version. The packaged desktop checksum matched and
QMP recorded a guest-initiated shutdown. [Live installation fixture](live-sync/README.md)

The feature patch, guest workspaces, live and native logs, input pins,
and published app are in
`~/.local/state/vinix/section18-activity-disk-rates.kgpc7S/disk-rates.tar.gz`.
The archive and a fresh restoration matched the complete byte and metadata
inventory. The archive SHA-256 is
`dda6676ad7c16cb8abe012dbc5b39a0b9a4dfd2aa9a1e59eb7a92915d04ee5c9`.

### Process network rate qualification

Revision `b61dcf1d9` passed 104 native integration checks and 16 heap
and lifetime checks. The tests covered measured zero, independent missing
or reset counters, unverified sample boundaries, and retained History
after exit and PID reuse. All six translations passed the font and
placeholder checks. History retained zero bytes over 100 rebuilds with
the frame pool warmed.

The `tests/activity-monitor/process-network-io/run.v` fixture passed on
AArch64 HVF and x86-64 TCG with kernels from `14021c7db`. On both guests
a UID 1000 worker received and sent exactly 384 bytes with one IPv4
loopback UDP datagram under the same accounting ID. The worker's counters
stayed unchanged while idle, its parent received no charges, and the
worker could not read PID 1's I/O counters. The x86-64 staging disk used
RAM-backed APFS.

The normal app hook published AArch64 version `1650712097 18551992`.
An isolated desktop completed the installation check in 13.5 seconds and
verified SHA-256
`123aa24f3af460623809a8233b377e7997ba717c60848152415d2014f49a4822`,
ownership, mode and version. The packaged desktop checksum matched and
QMP recorded a guest-initiated shutdown. [Live installation fixture](live-sync/README.md)

The source patch, native and guest logs, input pins, and published app
are in `~/.local/state/vinix/section18-activity-network-rates.rkXOcD/network-rates.tar.gz`.
The archive and a fresh restoration matched the complete byte and metadata
inventory. The archive SHA-256 is
`327a1658b3d535b9b8ed2615f7b34b6c7baf4abc980e39b3648af4cbec975b83`.

### Process page-fault rate qualification

Revision `073dc154c` passed 105 native integration cases and 16 heap and
lifetime cases. History tests checked measured zero, a rate below 0.1 per
second, a counter reset, unavailable and unverified samples, and retention
after exit and PID reuse. All six translations passed placeholder and glyph
checks. One hundred inspector rebuilds and frames retained zero bytes.

The process limits fixture passed in 6.5 seconds on AArch64 HVF and 39.6
seconds on x86-64 TCG with kernels from `14021c7db`. A UID 1000 process
sampled the same accounting identity before and after a sibling thread
touched demand-paged memory. The minor count rose by 40 on AArch64 and 44
on x86-64. The major count stayed unchanged. Root verified stable counts
while the worker was blocked, and the worker verified that it could not read
a foreign process's protected counters. The final fixture passes the
worker's delta through its existing pipe because the first x86-64 guest
could not report the worker's direct serial output.

The normal hook published AArch64 version `3596776439 18553168`.
An isolated desktop installed that binary in 13.1 seconds and checked
SHA-256 `5fd01ca5ca2c2e2180cc4fa7142e3a18c40584fda8254e7bd437add93809fdb4`,
the version, root ownership and executable mode. The packaged desktop
checksum matched and QMP recorded a guest-initiated shutdown.
[Live installation fixture](live-sync/README.md)

The source patch, input pins, native and guest logs, and published app are
in `~/.local/state/vinix/section18-activity-fault-rates.dUeVTr/fault-rates.tar.gz`.
The archive and a fresh restoration matched all 65 recorded inventory
entries. The archive SHA-256 is
`9440ca9e5bd22f94dc5ffefdc5d9e9f39ac3a6fcff1d5c98dff749202716c0b0`.

### Process CPU time split qualification

Revision `1149f455f` passed 107 native integration checks and 16 heap and
lifetime checks. The fixtures checked tick conversion, zero, missing or
overflowing fields, identity and exit handling, and all six localized labels.
One hundred History rebuilds and frames retained zero bytes. The diagnostics
page-fault and thread tests also passed with address and undefined-behavior
sanitizers.

The process limits fixture passed in 7.3 seconds on AArch64 HVF and 44.9
seconds on x86-64 TCG with kernels from `14021c7db`. A UID 1000 process
compared its split to `getrusage` around a sample with a stable accounting ID.
Root independently compared process and leader stat after a sibling thread
had joined. The process retained the sibling's user and system CPU time on
both guests. The ordinary process was denied access to the root sample.

The normal hook published version `228679240 18555272` from the pinned
commit. An isolated AArch64 desktop installed it in 13.9 seconds and verified
SHA-256 `042458cd5f710caa2f8a6f3d4c69d43ac1377860805a5fc9953907b35956b166`,
root ownership, executable mode, and the version. The packaged desktop
checksum matched and QMP recorded guest-initiated shutdown.
[Live installation fixture](live-sync/README.md)

The source patch, input pins, native and guest logs, and published app are
in `~/.local/state/vinix/section18-activity-cpu-split.5rTJTs/cpu-time-split.tar.gz`.
The archive and a fresh restoration matched all 68 inventory entries.
The archive SHA-256 is
`3b0de0ae39c655ffdf163fac2db85afe947e064186ca4b31d746901f667a0b77`.

### Process CPU utilization qualification

Revision `bab0bb16d` passed 109 native Activity integration checks and 16
heap and lifetime checks. History covered zero, over 100%, independent
counter resets, missing and unverified readings, clock rollback, duplicate
timestamps, and retention after exit and PID reuse. One hundred inspector
rebuilds and frames retained zero bytes. The new labels passed a focused
placeholder and glyph check in all six languages. The broad localization
suite failed the same four checks on this revision and on the frozen parent
revision `222f19e88`.

The process limits fixture passed in 7.2 seconds on AArch64 HVF and 32.8
seconds on x86-64 TCG using kernels from `14021c7db`. A UID 1000 process
matched its user and system CPU rates to `getrusage` across a monotonic
interval containing work. Root observed both rates reach zero across a
blocked interval for that same process. QMP recorded guest-initiated
shutdown on both boots.

The Activity Monitor hook published AArch64 version `2154151071 18559576`.
An isolated desktop installed it in 13.1 seconds and verified its SHA-256
`edd8c8489cc5bd52af703f32f347ebd3d3b78b65e934c3159977ddd395702b16`, version,
root ownership and executable mode. The packaged desktop checksum matched
and QMP recorded guest-initiated shutdown.
[Live installation fixture](live-sync/README.md)

The source patch, input pins, native and guest logs, and published app are
in `~/.local/state/vinix/section18-activity-cpu-rates.u7PoJl/activity-cpu-rates.tar.gz`.
The archive matched its complete typed inventory after fresh restoration.
Its SHA-256 is `b605f5b6755f8fe08c696aca45076b6f9184c3c38a00e814c84a3a5b13ce0f39`.

### Process GPU engine usage qualification

Revision `ddccbdf10` passed 112 native integration cases and 16 heap and
lifetime cases. Synthetic GPU readings exercised zero, rates over 100%,
counter resets, missing samples, clock ambiguity, exit and PID reuse. All
six localized labels passed the glyph check. One hundred inspector rebuilds
and frames retained zero bytes. An isolated copy of V's `os` module let
the native tests use external temporary space on the full macOS volume.

The process-table fixture passed on AArch64 HVF in 6.9 seconds and x86-64
TCG in 53.4 seconds with retained kernels from `14021c7db`. Both confirmed
the unavailable GPU marker with stable process identities and verified
exit accounting. Physical AGX timing remains unverified.

The normal Activity Monitor hook cross-compiled and stripped version
`987956518 18561104`. The initial shared package write ran out of host
storage. A retry published the same executable using filesystem compression
and atomic replacement. The QEMU package server returned the exact binary
and version from the shared store.
An isolated AArch64 desktop installed that exact build in 13.1 seconds
and verified SHA-256
`2443033960fafbe2eac019be25e13617943ab4f15c2ff7976455503fc3195431`,
the version, root ownership, and executable mode. The packaged desktop's
checksum matched and QMP recorded a guest-initiated shutdown.
[Live installation fixture](live-sync/README.md)

The source patch, input pins, native and guest logs, and installed bytes
are in `~/.local/state/vinix/section18-activity-gpu-history.ddccbdf10/activity-gpu-history.tar.zst`.
Its SHA-256 is
`8cff763d8829c540f3c09b41607846aa8da219fee414abfea3bac49eb2b4dbe2`.
The adjacent `RESTORE.md` uses the checked CPU utilization archive above
as the Zstandard delta base. A fresh restoration from durable storage
matched the original tar byte-for-byte and all 85 typed inventory entries.
The endpoint verification and its checksum are alongside the archive.

### History sampling gap qualification

Revision `a87805697` passed all 113 native integration tests and 16 heap
and lifetime tests. A baseline replay from `2017a8fad` displayed a 192 B/s
disk read rate across a failed monitor read. The fixed replay preserved the
earlier 64 B/s rate and left the missed interval blank. Other checks covered
paused refresh, repeated and regressing timestamps, counter resets,
identity loss and recovery. The heap checks retained zero bytes across
repeated History samples, rebuilds and frames. Native fixtures used a
private copy of V's `os` module to direct scratch to RAM on macOS.

The process-table checks passed on AArch64 HVF and x86-64 TCG with the
retained `14021c7db` kernels. Both guests verified the live process identity,
unavailable GPU marker and retained accounting after exit. The desktop
History gap cases used synthetic observations in the native suite.

The normal Activity Monitor hook built AArch64 version `4106303773 18561776`.
An isolated desktop verified the installation, root ownership, executable
mode, original packaged desktop checksum and guest-initiated shutdown. The
shared package server also returned the exact binary and version. The binary
SHA-256 is `f185c34953b9f9d8eb544fab84097059a96eed1c840841c55d14a908e3d18a0b`.
[Live installation fixture](live-sync/README.md)

The source patch, input pins, native and guest logs, app and publication
receipts are in
`~/.local/state/vinix/section18-activity-rate-gaps.a87805697/activity-rate-gaps.tar.zst`.
Its SHA-256 is
`5e11d450f9f1e9c041d0c6f93e7fb21dae64be4619c5deb1d156aa4f01a2af68`.
The adjacent `RESTORE.md` pins the CPU utilization archive used as the
Zstandard delta base. A fresh restoration from disk reproduced the original
tar byte-for-byte and matched all 80 typed inventory entries.

### History rate report qualification

Revision `557b10490` passed all 114 native integration tests and 16 heap
and lifetime tests. The process inspector exported a mode-0600 report
after a simulated process exit. Its unwrapped rows retained measured
zeroes and completed disk, network, CPU, GPU, fault and wakeup rates. A
missed sample retained its timestamp without creating a rate. The heap
check released all allocations across 100 History report encodes.

The normal Activity Monitor hook built AArch64 version
`2032683793 18563152`. An isolated AArch64 desktop verified the installation,
ownership and executable mode, the packaged desktop's checksum, and
guest-initiated shutdown. The shared package endpoint returned the same
executable and version. The binary SHA-256 is
`0500e187770b4c5a369490a0b7770d83e8b4fb6dc00bc9d3c6fb07f734168245`.
[Live installation fixture](live-sync/README.md)

The source patch, native and guest logs, built app and publication receipts
are in `~/.local/state/vinix/section18-activity-history-report.557b10490/activity-history-report.tar.zst`.
Its SHA-256 is
`a0be4388c1a0fae01eff6d6ce9ad853b124925041b1c65371975a49c21ba9e81`.
The adjacent `RESTORE.md` pins the CPU utilization archive used as the
Zstandard delta base. A fresh restoration from disk matched the original
tar byte-for-byte and passed the complete typed inventory check.

### Shareable History rates qualification

Revision `d7cd7fd59` passed 116 native integration cases and 16 heap and
lifetime cases. The report fixture used synthetic observations and saved
through the History action after process exit. It checked the exact
relative times, measured zeroes and a missed interval. The rates-only
file omitted identities and raw diagnostics that appeared in the detailed
report. Saving over a mode-0644 file replaced it with a mode-0600 report.
Both save actions fit at 180, 320 and 900 pixels wide, and the new label
passed the glyph check in all six languages.

The normal Activity Monitor hook built exact revision `d7cd7fd59` as
AArch64 version `1826490032 18565280`. An isolated AArch64 guest verified
its installation, executable ownership and mode, preserved packaged
desktop bytes and shut down from the guest. The shared package endpoint
returned the same executable and version. The executable SHA-256 is
`2254c36ccb908866d507b47d8efeb1189b9a83e6edd453f21e67daa65ec7b228`.
[Live installation fixture](live-sync/README.md)

Source, native and guest logs, app and publication receipts are in
`~/.local/state/vinix/section18-activity-shareable-rates.d7cd7fd59/shareable-rates.tar.zst`.
Its SHA-256 is
`4b18e378e57157eb48701a32c97088e4916c6257332af0940081bee8747e1a4d`.
The adjacent `RESTORE.md` pins the CPU utilization archive used as the
Zstandard delta base. A fresh restoration from durable storage matched the
original tar byte-for-byte and verified the complete typed inventory.

### Resident memory change qualification

Revision `364058371` passed 118 native integration cases and 16 heap and
lifetime cases. The new coverage checks exact signed byte changes and
measured zero, retains completed changes across pauses and process exit,
and requires a new baseline after missed or unverified observations. It
also verifies the private report, the exact shareable rates output and all
six localized labels. One hundred repeated inspector and report rebuilds
retained zero bytes.

The standard hook built the committed sources and published AArch64
version `1527513161 18567256`. The local package server returned the same
binary and version byte for byte. The binary SHA-256 is
`f179b1448f93980c8af576eeb6208147a8ee63bd573af88981f28831d0fca4b7`.
An isolated AArch64 HVF guest installed the exact binary and version in
13.5 seconds, verified ownership, mode and packaged desktop identity, and
shut down from the guest.
[Live installation fixture](live-sync/README.md)

The source, native logs, build and publication receipts and guest evidence
are in `~/.local/state/vinix/section18-activity-resident.2wbi9g/activity-resident.tar.gz`.
Its SHA-256 is
`2d82bd3e9aaa823da99b444b3174e73b6ab5ec2c79fc7229ba900df54d1a10e0`.
A fresh restoration matched all 44 typed inventory entries and the exact
published executable and version.

## Inspector open-file limits

The process inspector's **Files** tab shows the soft and hard open-file
limits above the descriptor list. The soft limit applies to new file
descriptors. The hard limit caps the soft limit. Activity Monitor verifies the
selected live process's accounting ID before and after reading the
`Max open files` row from `/proc/PID/limits`.

Zero is shown as `0`. An unlimited value appears as **Unlimited**.
Unreadable, malformed or ambiguous limits appear as **Unavailable**. The rows
disappear when the process exits. The process report and history retain their
existing fields.

### Open-file limits qualification

```sh
v -path '@vlib|@vmodules|tests/hardware-platform' run tests/activity-monitor/open-file-limits/run.v \
  --arch aarch64 --kernel /path/to/vinix --state-dir /path/to/state
```

Use `x86_64` and a matching kernel for the other target. The fixture compares
the Activity Monitor parser's results with `getrlimit(RLIMIT_NOFILE)` for
root and a UID 1000 child. It reads the child's zero limits from the parent
while the child is alive and checks that the accounting ID stays stable
across both proc reads.

Revision `535eb384b` passed 88 native integration cases and 16 heap and
lifetime cases. The inspector retained zero bytes across 100 cached line
rebuilds and frames. The native tests cover missing and malformed values,
unlimited values, PID reuse, all six locales, and the existing report
format. The Vinix fixture passed with retained kernels from `14021c7db`
under AArch64 HVF and x86-64 TCG. The x86-64 run used a 350-second deadline
under host load.

The normal Activity Monitor hook published AArch64 version
`2913403778 18482248`. An isolated guest booted the retained production
desktop baseline and installed the exact published executable with SHA-256
`8c77d72f4cbfa4e933b6709ef5c0336f23e02d208e81ac548f343ffb5515e88a`.
The observer verified the installed version, ownership and mode and the
packaged desktop's checksum. QMP recorded guest-initiated shutdown.
[Live installation fixture](live-sync/README.md)

The source patch, kernel pins, native logs, both kernel guests and the live
installation workspace are in
`~/.local/state/vinix/section18-activity-open-file-limits.zBoDPI.tar.gz`.
The archive matched the complete retained inventory and has SHA-256
`c49befe4a1b97da1d6a713c633a9242bd8ea0135e7d3318278ab7e921a93bf2c`.

## Inspector filesystem credentials

The process inspector's **Files** tab shows the filesystem UID and GID from
the fourth values on the `Uid` and `Gid` lines in `/proc/PID/status`. The file
creation mask comes from `Umask` and appears as four octal digits, including
`0000` for a zero mask.

These rows require protected process access and the same positive accounting
ID before and after the sample. Each missing or malformed field shows
**Unavailable**. The rows disappear when the process exits or its PID is
reused.

### Filesystem credential qualification

Revision `869d95c9d` passed all 100 native integration tests. Tests checked
independent malformed fields, genuine zero, four-digit octal formatting,
PID reuse, and the labels in all six desktop languages. All 16 lifetime
and heap cases passed. Repeated inspector rebuilds retained zero bytes.

The process limits fixture passed with the pinned
`14021c7db` kernels in 5.8 seconds on AArch64 HVF and 34.1 seconds on x86-64
TCG. The replay recovered both kernels from retained boot media and verified
their digests after a host restart. The root fixture set filesystem UID 2402
and GID 2403 while the other UID and GID values remained zero. It verified
`0027` and genuine zero against `umask`, including the kernel's raw
`Umask: 00` spelling. UID 1000 verified
its own IDs and `0077` and was refused the protected view of root's status.
[Process limits fixture](#open-file-limits-qualification)

The standard hook published AArch64 Activity Monitor version
`3512784485 18523496`. An isolated AArch64 desktop installed the exact binary
in 13.8 seconds and verified SHA-256
`51c67dc85389fb1db75d172dcdf98b81c4b107e375add150058826c324adf62f`.
The observer also checked the version marker, mode, owner, and packaged
desktop checksum. QMP recorded a guest-initiated shutdown.
[Live installation fixture](live-sync/README.md)

The source patch, native logs, both guest runs, and the published binary and
installation replay matched the complete retained inventory in
`~/.local/state/vinix/section18-activity-filesystem-credentials.waUUq3/activity-filesystem-credentials.tar.gz`.
Its SHA-256 is
`1aee7265116d77fe98dcc60188bb3d31242ebe63e295d5c1753e47e4b5359fcc`.

## Inspector process memory limits

The process inspector's **Memory** tab shows the live process's locked memory
and the soft and hard limits for locked memory and virtual address space. It
shows exact bytes for finite values, including zero, and labels unlimited or
unavailable values. Each limit is available independently.

One `/proc/PID/limits` read supplies both memory limits and the Files tab's
open-file limits. Locked memory comes from `VmLck` in the same sample's
process status. The inspector checks the kernel accounting ID before and
after reading the proc files and clears the values when the process exits.

### Process memory limits qualification

The [process limits fixture](#open-file-limits-qualification) also checks
`RLIMIT_MEMLOCK` and `RLIMIT_AS` against `getrlimit` for root and UID 1000.
The ordinary child locks and unlocks a real page and the same parser observes
zero, one page, and zero bytes. The parent also verifies the child's locked
memory while the child is live under the same accounting ID.

Revision `66e9c612b` passed 89 native integration cases and 16 heap and
lifetime cases. The inspector retained zero bytes across 100 repeated line
rebuilds while alternating the Memory and Diagnostics tabs. The native
cases checked all six desktop locales, independent resource availability,
zero and unlimited values, PID reuse, and the original report format.
Both guests passed using pinned `14021c7db` kernels under AArch64 HVF and
x86-64 TCG.

The normal Activity Monitor hook published AArch64 version
`1100335642 18489912`. An isolated desktop installed the published executable
with SHA-256 `abe57f85914694a4922afaf77a2dfe97c6be794d94862fbdfd598cc79c60c48a`.
QMP recorded a guest-initiated shutdown.
[Live installation fixture](live-sync/README.md)

The verified archive contains the source patch, kernel pins, native logs,
both kernel guests and the installed desktop workspace. It is
`~/.local/state/vinix/section18-activity-memory-limits.7PbAIy.tar.gz` with SHA-256
`c09af5ea2954f29b13043142e61b5448add546bf882daed7b44936fa01b96fe5`.

## Inspector process security

The **Overview** tab shows whether the process leader has enabled
`NoNewPrivs`, its seccomp mode and its installed filter count. Each row shows
its own availability. Disabled mode and a count of zero are valid values.
Activity Monitor reads these fields from the sampled `/proc/PID/status` and
requires the same positive kernel accounting ID before and after the other
proc reads. When the selected process exits or the PID is reused, the live
rows disappear. The process report continues to include its raw status
snapshot.

### Process security qualification

The [process limits fixture](#open-file-limits-qualification) checks the same
status parser against a root process and ordinary UID 1000 children. It
observes disabled mode and a count of zero, stacks two filters and compares
the live child's context to the parent's reading, then observes strict mode
in another child. Each observation verifies the accounting identity.

Revision `8e9a9be32` passed 91 native integration cases and 16 heap and
lifetime cases. Checks covered missing, duplicate and malformed status
fields, PID reuse, report output, and glyphs in all six languages. The
inspector retained zero bytes across 100 cached line rebuilds and frames.
The process limits fixture passed with retained kernels from `14021c7db`
under AArch64 HVF and x86-64 TCG.

The normal Activity Monitor hook published AArch64 version
`2807745129 18496096`. An isolated guest booted the pinned production desktop
baseline and installed the exact published executable with SHA-256
`935aa5983787051b7e08f32404a3f4629a9376fd0c063f078c21fc648fbb4861`.
The first live replay reached its RAM volume's free-space limit while staging
the boot image. The successful replay used a volume with more free space,
and QMP recorded guest-initiated shutdown.
[Live installation fixture](live-sync/README.md)

The source patch, kernel pins, native logs, both kernel guests and the live
installation workspace are in
`~/.local/state/vinix/section18-activity-process-security.Gun929.tar.gz`.
The archive matched the complete retained inventory and has SHA-256
`f47b628249153a9eb65621dd1368cc51b7f7590910d85c7930ed0ddc0819fd6a`.

## Inspector process page faults

The process inspector's **Memory** tab shows cumulative minor and major
page-fault counts for the live process. It reads `minflt` and `majflt` from
`/proc/PID/stat`. The totals include every thread in the process, including
threads that already exited. Reaped child processes have separate counters.

The rows distinguish a kernel-reported zero from **Unavailable**. They
require protected process access and a matching positive accounting ID on
both sides of the read. The rows disappear when the process exits or the
PID is reused.

### Process page-fault qualification

Revision `afedf9cca` passed all 98 native integration cases and 16 heap and
lifetime cases. Tests covered nonzero major counts, zero and unavailable
values, `u64` overflow, malformed rows, PID reuse, and label rendering in all
six desktop languages. One hundred inspector rebuilds and frames retained
zero bytes.

The [process limits fixture](#open-file-limits-qualification) passed with
the pinned `14021c7db` kernels in 5.8 seconds on AArch64 HVF and 33.8 seconds
on x86-64 TCG. A UID 1000 worker touched 32 demand-paged anonymous pages
from a sibling thread. The process had 32 more minor faults than its
leader on each guest. A reaped child produced another 35 faults on AArch64
and 37 on x86-64. The worker checked its sample against `getrusage` and
verified refusal of protected access to the root process. Root compared
the blocked worker's process, leader, and reaped-child fields in procfs.
Both guests observed zero major faults in this workload.

The standard hook published AArch64 Activity Monitor version
`2082979365 18519584`. The isolated desktop guest installed the executable
with SHA-256 `1de5e5cba2c7c4011be62217a1378af913697dfbebe2352126bebd8276fb07b1`.
It checked the installed version, owner and mode, and the packaged
desktop's checksum. QMP recorded a guest-initiated shutdown.
[Live installation fixture](live-sync/README.md)

The archive contains the source patch, native logs, both process-limit guest
workspaces and the publication and installation evidence. The typed archive
comparison verified the complete retained inventory in
`~/.local/state/vinix/section18-activity-page-faults.8lNGYR/activity-page-faults.tar.gz`.
Its SHA-256 is `fc97e9c4b92fdcfe7b8885bb737022080113caca97d916c3abd016e646cde934`.

## Inspector capability masks

The **Overview** tab shows the live process leader's inheritable, permitted,
effective, bounding, and ambient Linux capability masks as 16-digit
hexadecimal values. The masks can be compared with `CapInh`, `CapPrm`,
`CapEff`, `CapBnd`, and `CapAmb` in `/proc/PID/status`. A mask of
`0000000000000000` means the kernel reported no capabilities in that set.
Missing or invalid fields display **Unavailable**.

The formatted rows require protected process inspection and the same
positive accounting ID before and after the read. They disappear when the
inspected process exits or its PID is reused.

### Process capability qualification

Revision `aa87f51f8` passed all 96 native integration and 16 heap and
lifetime cases. The tests checked independent missing and malformed masks,
hexadecimal formatting, PID reuse, and label glyphs in all six desktop
languages. The manual-free inspector retained zero bytes across 100 cached
line rebuilds and frames after the formatter switched to a fixed-size stack
buffer.

The [process limits fixture](#open-file-limits-qualification) passed with
the pinned `14021c7db` kernels in 6.5 seconds on AArch64 HVF and 54.8 seconds
on x86-64 TCG. An isolated root child dropped `CAP_CHOWN` from its
effective, permitted, and bounding sets. Both guests matched all five
reported masks to `capget` and `prctl`, checked zero masks under UID 1000,
and verified that protected capability inspection denied the ordinary
reader access to the foreign process.

The standard hook published AArch64 Activity Monitor version
`4049411364 18515152`. The isolated guest installed the executable with
SHA-256 `18ae5d0fbf3ed8894c9184601d05274978eeac14e96e2604be9e168e30a5cfc5`.
It verified the installed version, owner and mode and the packaged desktop's
checksum. QMP recorded a guest-initiated shutdown.
[Live installation fixture](live-sync/README.md)

The typed archive comparison matched the retained guest workspaces, native
logs, source patch, and publication proof. The archive is
`~/.local/state/vinix/section18-activity-capabilities.Gmip8H/activity-capabilities.tar.gz`
with SHA-256 `82059c9373423df43177d4cebbd245a7aaf6b19a767962195254012408a26cbc`.

## Inspector leader CPU affinity

The **Overview** tab shows the live process leader's CPU affinity as a
compact CPU list, such as `0,2-4`. The kernel's `sched_getaffinity` result
intersects the leader's configured affinity with present CPUs. Group-level
CPU placement has its own **Effective CPUs** row in **Groups**.

Activity Monitor requires the same positive accounting ID on both sides of
the read and a successful protected process inspection. A missing or denied
read appears as **Unavailable**. The live row disappears after process exit
or PID reuse.

### Leader CPU affinity qualification

Revision `a812e7819` passed 92 native integration cases and 16 heap and
lifetime cases. The inspector retained zero bytes across 100 cached
rebuilds and frames. The native cases verified compact ranges through CPU
63, unavailable data, PID reuse, report contents and all six localizations.

The [process limits fixture](#open-file-limits-qualification) passed with
the pinned `14021c7db` kernels under AArch64 HVF and x86-64 TCG. It compared
live root and UID 1000 masks against the scheduler and verified the process
accounting IDs. The Arm kernel booted with CPU 0. The x86-64 child narrowed
its mask to CPU 1. On both architectures the reader withheld a foreign
process's mask under the existing inspection permissions.

The normal Activity Monitor hook published AArch64 version
`3004336990 18500672`. An isolated AArch64 desktop installed the exact
published executable with SHA-256
`c8c34bf8fc607d0c5920cb587dfa639bb0f9fb3fb22a0d78612d65a793c1d6f2`.
The observer verified its version, ownership and permissions, and QMP
recorded guest-initiated shutdown. [Live installation fixture](live-sync/README.md)

The complete guest workspaces and the publication proof are in
`~/.local/state/vinix/section18-activity-affinity.aK5ZGd`. The durable copies
were independently compared with the retained files.

| Archive | SHA-256 |
| --- | --- |
| `arm.tar.gz` | `3de2b9746e85a7f2e941aba54573b765f6827e99f8d5da99d14c6d645b2e6b9b` |
| `x86.tar.gz` | `c088affe0c6055ef2803401ae95db83b21b6d68896381b38d194f2c9eaeee1ad` |
| `qualification.tar.gz` | `4ac271cba5cefa51f02d3edaa20f2822c0ad7aee8d3909e361892bcbd5e42144` |

## Inspector leader scheduling

The **Overview** tab shows the live process leader's scheduling policy,
nice value and fixed real-time priority. Normal and batch scheduling use
nice values from −20 to 19. FIFO and round-robin scheduling use fixed
priorities from 1 to 99. A real-time priority of `0` means the policy has
no fixed real-time priority.

Activity Monitor reads the fields together from the leader's
`/proc/PID/task/PID/stat`, checks protected inspection access and verifies
the selected process's accounting ID before and after the read. A live
process with unreadable or missing leader data shows **Unavailable**.
The rows disappear when the inspected process exits or its PID is reused.

### Leader scheduling qualification

Revision `0fd26995c` passed all 94 native integration checks and all 16 heap
and lifetime checks. The fixture covered invalid and unavailable fields,
PID reuse, text export, and the label glyphs in all six desktop languages.
One hundred inspector rebuilds and frames retained zero bytes. The native
runner used an explicit RAM-backed scratch path after the host temporary
directory ran out of space.

The [process limits fixture](#open-file-limits-qualification) passed with
the same `14021c7db` kernels on AArch64 HVF in 6.8 seconds and x86-64 TCG in
57.7 seconds. Root switched to round-robin scheduling with priority 12
and restored the default. The UID 1000 child switched to batch scheduling
and set its nice value to 7. Root read the child's live values. Both guests
withheld the protected scheduling details from a foreign ordinary reader.

The standard hook published AArch64 Activity Monitor version
`2690814160 18507552`. The isolated desktop guest installed the executable
with SHA-256
`228e85c39e2b9e3a9e31733ecd9b37cda2cbadfb2ae0382c065f88eb3b24f690`.
The fixture verified its version, mode and owner and checked the packaged
desktop's checksum. QMP recorded guest-initiated shutdown.
[Live installation fixture](live-sync/README.md)

The retained guest workspaces, publication proof, source patch, native logs
and input pins are in
`~/.local/state/vinix/section18-activity-scheduling.Q4geAn/activity-scheduling.tar.gz`.
The durable archive matched every file and metadata entry. Its SHA-256 is
`f2bb13720fe9dd1b881158d9fafb77385895f0f44dd1837b1193f95d21bc0241`.

## Energy

Activity Monitor shows signed battery power, voltage, current and charge
history. **CPU package power (RAPL)** shows the boot CPU package's average
power in watts on supported x86-64 systems. The kernel publishes this
read-only value in
`/sys/class/powercap/intel-rapl:0/vinix_package_power_mw` from consecutive
thermal polling samples. Reads of this file use the cached samples.

The reading is unavailable until two valid polls have completed. Failed
reads, counter resets, samples more than five seconds apart, and a sample
more than five seconds old suppress the value. Older kernels and machines
without RAPL use the same unavailable state. The package reading is separate
from battery power and per-process energy instrumentation remains open.

### Package power qualification

Revision `2f5436f72` passed six thermal test files, 80 Activity integration
checks and 16 lifetime checks. Thermal tests cover rollover, reset and stale
sample handling. Activity tests cover the package value independently of
battery power, including a zero reading and missing or invalid data. The
repeated Energy view check retained zero bytes.

Isolated AArch64 and x86-64 kernels built from `d0e69f381` plus the feature
patch. Both thermal guests verified that the kernel leaves the package power
file absent when their virtual hardware exposes no RAPL registers. Physical
x86 hardware with RAPL remains unqualified. The post-commit hook built and
published the AArch64 Activity Monitor binary to the live app directory. Its
SHA-256 is
`cc102dfe0b90ca9e79770dbc3bce9eb5dbb2ec264b7349ddcc5e1fefa9f67689`.

The source patch, kernel builds, generated C, complete guest workspaces and
host results are in
`~/.local/state/vinix/section18-rapl-package-power/rapl-package-power.tar.zst`.
The archive matched the workspace's bytes, paths, types, modes and links.
Its SHA-256 is
`87448348174ae3934e7d7d1a4934c70216e66e74e095ff68e27021758602df37`.

## Groups

Open **Groups** in Activity Monitor to see the processes in the current
snapshot grouped by their full unified cgroup path as reported by procfs.
Each row shows the live process counts for the direct group and its subtree
when Activity Monitor can verify an accessible count file. A row labeled
**Sampled processes** counts the members in Activity Monitor's snapshot.
**Descendant limit** and **Depth limit** show the group's configured bounds
on the number of descendant groups and nesting levels below it. The view
shows `0` for a zero limit, **Unlimited** for `max`, and a dash when a limit
cannot be verified.
**Local freeze** reports the group's own `cgroup.freeze` value as **On** or
**Off**. **Effective freeze** reads the `frozen` state from `cgroup.events`.
An ancestor can freeze a group whose local setting is off. Each field shows
a dash when its own control is unavailable. **Population** shows whether
the group or a descendant contains a live process using `populated` from
the same file. The one-second refresh reads `cgroup.events` once when
either field is visible. A field scrolled into view gets its value on the
next refresh.

**Available controllers** lists the names in `cgroup.controllers`.
**Enabled for child groups** lists the names in `cgroup.subtree_control`.
An empty list displays **Empty**, and an unavailable list displays a dash.
Each list refreshes while its own row is visible.

**Configured CPUs** and **Configured memory nodes** show the IDs selected
locally in `cpuset.cpus` and `cpuset.mems`. A verified unset selection shows
**Inherited**. **Effective CPUs** and **Effective memory nodes** show the
resulting selections from `cpuset.cpus.effective` and `cpuset.mems.effective`.
A verified empty effective list shows **Empty**. Every row refreshes while
visible, shows ID zero as `0`, and shows a dash for an unavailable or malformed
control. Vinix exposes the sets for compatibility reporting. Actual CPU and
memory placement can differ.

**Group CPU time** reads the kernel's cumulative CPU time for the group and
its descendants, including work retained after members exit. **Sampled CPU
time** sums the cumulative time of currently sampled members when the kernel
group total is unavailable. **Charged memory** shows the group's hierarchical
anonymous commitment and kernel reservations from the controller's latest
snapshot. The kernel refreshes charges about once a second. **Sampled RSS**
adds the current sampled members' resident memory when a verified controller
snapshot is unavailable. Shared pages can contribute to multiple members'
resident sets. GPU time uses sampled members. Sampled CPU and GPU times
include work done before a member joined and can fall as members leave.

**Disk reads** and **Disk writes** show cumulative physical-device bytes
accounted to the group and its descendants. **Disk read operations** and
**Disk write operations** count completed device requests. All four totals
come from the same verified `io.stat` snapshot, include I/O retained after
a member exits and can include I/O from a group outside the process
snapshot. An unsupported or unverifiable group displays a dash. A verified
idle group reports zero.

**Disk read rate** and **Disk write rate** show bytes per second. **Disk read
ops/s** and **Disk write ops/s** show completed requests per second over the
same interval. A verified interval with no completions reports zero. The
first sample, a missing control, a changed group identity or a counter
reset leaves the interval rates unavailable until two valid samples agree
on the group identity and all counters advance or stay steady.

**Top disk for reads** and **Top disk for writes** show the device with the
most cumulative bytes in each direction and its byte count. The device uses
the `major:minor` identifier from the same verified `io.stat` snapshot as
the totals. Equal byte counts choose the lower numeric device identifier.
A direction with no bytes shows zero without a device. An unavailable
snapshot shows dashes.

**Devices with local I/O limits** counts the device IDs with any finite
byte or operation rate in the group's verified `io.max`. **Local I/O limit
types** uses the same snapshot to show the rates configured locally, in bytes
per second, operations per second, or both. A group with no configured
limits shows zero devices and **None**. An unavailable control shows a dash
for both fields. An ancestor can still impose its own disk limits. Disk usage
and local limits are sampled independently.

**Subtree tasks** counts threads in the group and its descendants. **Group
task limit** shows the configured limit, including zero or **Unlimited**.
Ancestors can impose their own limits. **Peak tasks** shows the largest
subtree task count over the group's lifetime. **Quota denials** counts
admission attempts rejected by this group's limit, including attempts from
descendants. A denial by an ancestor appears in that ancestor's counter.
Unavailable or invalid controls display a dash. These fields describe the
controller and can include tasks outside the current process snapshot.

**Memory pressure** shows the kernel's normal, high or critical state for
the group's memory controller. High corresponds to usage above `memory.high`.
Critical means usage reached the hard limit. **CPU throttle events** and
**Disk throttle events** count cumulative controller events. The three
values share the verified `resource.pressure` read with charged memory.
Without a complete pressure summary they show dashes. A measured zero
remains visible as zero.

**Scheduled CPU throttle time** uses `throttled_usec` from the same verified
`cpu.stat` snapshot as group CPU time. When quota throttling begins, the
controller adds the remaining duration of the exhausted period to the group
that ran out of CPU quota. The cumulative total survives member exit. The
global root and groups without a readable counter show a dash. Very short
intervals display in microseconds.
**CPU periods elapsed** shows the cumulative `nr_periods` count from the
same snapshot. The kernel advances the count when charging CPU work,
including for an unlimited local quota. Zero is a measured count. The
global root and groups without a verified field show a dash.

**Memory high threshold** and **Memory limit** show the selected group's
configured `memory.high` and `memory.max`. The controller's unlimited value
appears as **Unlimited**. Ancestors may impose tighter thresholds and limits.
**Memory high events** and **Memory limit events** show the cumulative
events charged to that group's controller. Each value comes from the same
verified pressure snapshot as charged memory. Missing or invalid fields show
their own dash.

**Peak charged memory** shows the highest charge recorded by the controller
for the group and its descendants, including work from processes that have
exited. It reads `memory_peak` from the verified `resource.pressure` snapshot
with current charged memory. A measured zero displays as a byte count. The
global root and older kernels without the field display a dash. The snapshot
avoids the process-table and page-map walk required by `memory.peak`.

**Anonymous charge** includes committed anonymous bytes, including
nonresident backing. **Kernel reservations** shows the controller's
conservative kernel-capacity reservations. Both are hierarchical values from
one verified `memory.stat` read. Each one-second refresh samples at most one
group with visible breakdown fields. In tall windows it rotates through
them and displays previously verified values between reads while the
viewport, group identity and control remain valid. Zero stays visible as
zero bytes. Missing or unverified fields, including at the global cgroup
root, show a dash. The total and peak come from the maintenance snapshot, so
they can reflect a different instant.

**Out of memory events** counts OOM enforcement decisions charged to this
group's `memory.max`. **OOM kill targets** counts the processes selected for
`SIGKILL`. A group with `memory.oom.group=1` can select several processes
in one event. Both counters use a single verified `memory.events` read and
remain available after the targets exit while the view can identify the
group. A valid zero displays as zero. Each unavailable field displays a dash.

**OOM policy** shows the current setting from the group's verified
`memory.oom.group`. **Largest process** selects the process with the most
anonymous memory. **Whole group** selects all eligible processes in the
group and its descendants when that group's limit triggers enforcement.
An ancestor's limit uses the ancestor's policy. The global root and groups
without a verified setting show a dash. Policy changes preserve the
cumulative OOM counters.

**Swap usage** shows the logical nonresident anonymous bytes charged to the
group and its descendants. **Swap limit** displays the group's configured
maximum. A verified `max` displays as **Unlimited**, zero displays as a byte
count, and each missing or invalid value displays its own dash. Sampling
leaves the global root's swap fields unavailable to avoid a process-table
walk at every refresh. **Swap limit denials** displays the cumulative number
of swap reservations rejected by the group's own limit, including requests
from descendants. It reads `swap_max_events` from the verified
`resource.pressure` snapshot. The count survives member exit and limit
changes. A real group shown at a namespace root can report all three fields.

Group sampling runs while the view is active. It requires the process table
and the procfs status before and after a membership read to agree on a nonzero
accounting ID. The skipped count covers unavailable identities and records
beyond the snapshot limit. A member without a GPU counter makes its group's
GPU total unavailable. The view finds candidates in the caller's mount table
and checks the device and inode on the actual count descriptor against
`/proc/PID/cgroup_identity`. The identity includes the sampled process's
accounting ID and the group's path. Older kernels and inaccessible or
unverified cgroup mounts use sampled counts.

Activity Monitor opens `cpu.stat`, `cpu.max`, `resource.pressure`, `io.stat`,
`io.max`, `memory.events`, `memory.oom.group`, `memory.swap.current`,
`memory.swap.max`, `pids.current`, `pids.max`, `pids.peak`, `pids.events`,
`cgroup.stat`, `cgroup.max.descendants`, `cgroup.max.depth`, `cgroup.freeze`,
`cgroup.events`, `cgroup.controllers`, `cgroup.subtree_control`, `cpuset.cpus`, `cpuset.mems`,
`cpuset.cpus.effective` and `cpuset.mems.effective`
relative to the same pinned directory as the verified process-count file.
Live lookups refuse links and nested mounts.
Reading the pressure snapshot avoids a fresh walk of process page tables.
For the global cgroup root, Groups displays sampled CPU and resident memory
and dashes for disk, memory controls, pressure and tasks. Its task count
would require a process-table scan with the PID lock held. A cgroup namespace
rooted in a real group can display its verified counters. The view lists
groups represented in the process snapshot.

The Activity host test runner includes `tests/activity_groups_test.v` for
grouping, unavailable data, PID reuse, rendering and view navigation. The
allocation tracker also exercises repeated group sampling and scrolled frames.
With Groups source revision `8e7afefc8`, the host runner passed all 77
integration cases, including the six-language font check, and all four
Activity lifetime cases. The Groups test retained zero bytes after 24
sampling and drawing cycles. At that revision the stock runner stopped at
the Startup Apps allocation test, which retained 375,200 bytes. An independent
run also reproduced three preference fixture failures. The post-commit hook
built the AArch64 app and published it to the guest-sync store.

The evidence and executable are under
`~/.local/state/vinix/activity-resource-groups-20261201`. The checked inventory
receipt beside that directory has SHA-256
`edb9646a85b6e0c595492cb722fccae9762fbb8a78320fb5b74cfcd011af3a56`.

### Live group count qualification

Activity Monitor revision `ad2b8822b` passed 78 integration cases and all
15 heap cases. The Groups checks exercised a misleading mount, stale PID
identity, a changed membership path, malformed counts and a substituted
symlink. Twenty-four live count sampling and drawing cycles retained zero
bytes. The post-commit hook built and published the AArch64 app.

The AArch64 and x86-64 production kernels built from `fab0c9b73` with the
procfs and cgroup changes in `ad2b8822b`. Both QEMU fixtures matched the
reported device and inode against the real file through migration and
checked the PID and cgroup namespace boundaries. Each passed two consecutive
1,000-read batches with unchanged slab counts.

The verified archive is
`~/.local/state/vinix/section18-activity-cgroup-live/activity-cgroup-live.tar.zst`
with SHA-256
`ac22dfc57f09968758ddf72bcfb33447e32bc9cf241e09adbe22200419f996f1`.
It contains the kernel builds, guest workspaces, host tests and published app.

### Group CPU time qualification

The `f14dbc1f8` reader passed the AArch64 HVF and x86-64 TCG guests using
the retained cgroup-enabled kernels from the live count qualification. In
both guests, a descendant's CPU time remained in its own and its ancestor's
counters after the descendant exited. A cgroup namespace rooted in a real
group could still read its CPU time. The reader refused the global root's
placeholder and a same-device bind over `cpu.stat`.

The Activity desktop host suite passed 81 integration and 16 lifetime cases.
It covered substituted paths, invalid usage values, valid zero, both CPU
labels and all six desktop languages. Twenty-four live sampling and drawing
cycles retained zero bytes.

The post-commit hook built and published the AArch64 Activity Monitor app
from the same revision. The executable SHA-256 is
`74a0d44abcbdf77567867335f9401e87d2db9d2fd3d8eeff2f12b7f093a10523`.

The source patch, kernel digests, guest workspaces, host logs and published
app are in
`~/.local/state/vinix/section18-activity-group-cpu/activity-group-cpu.tar.zst`.
The archive SHA-256 is
`833a02ed8c8494f0e7dbb3c2e0e5e72fd1a4eb6104d48e0ab2f5a6e79ff14e67`.
The decoded archive matched every path, byte, type, mode and link target in
the evidence directory.

### Group CPU utilization qualification

Revision `50dbb95b4` passed all four native control reader test files,
100 Activity Monitor integration cases, and 16 lifetime and heap cases.
The Groups test verified a displayed 200% interval, zero on idle, and
fresh baselines after counter rollback, lost controller access, group
replacement and view changes. Twenty-four live Groups refreshes and
draws retained zero heap bytes.

The `cpu-utilization` fixture passed on AArch64 HVF in 6.3 seconds and
x86-64 TCG in 31.0 seconds with the retained `14021c7db` kernels.
Both guests reported positive use for the leaf and ancestor after the
worker exited, measured zero for the next idle leaf interval, and
refused a same-device bind over `cpu.stat`.

The standard post-commit hook published AArch64 version
`2965468121 18538128`. The stock host package server returned the exact
published bytes and version. A separate AArch64 HVF desktop guest
installed that version in 12.3 seconds using the normal sync helper.
It verified the installed SHA-256, mode and ownership, and preserved
the original packaged desktop executable. QMP recorded guest shutdown.

The archive, including the linked fixtures, source patch and logs, is
`~/.local/state/vinix/section18-activity-cpu-utilization.9ED6wR/group-cpu-utilization.tar.gz`.
Its SHA-256 is `79afa3d95935415c65aa3a8dba0f77344d622687a5f8536a89c5f43bb71952ef`.
The inventory SHA-256 is
`655d463a1767856b23e91a67a09714bd092760eb727bbe52476dac4655cdc240`.
The archive and a fresh RAM restoration matched the complete inventory.

### Group user and system CPU time qualification

Revision `1602fe4b0` passed the `process-counts` fixture on AArch64 HVF and
x86-64 TCG using the retained cgroup-enabled `ad2b8822b` kernels. Both user
and system CPU time grew in a descendant and its ancestor and remained
readable after the descendant exited. The sum matched the total within
one microsecond. UID 1000 read both counters at its cgroup namespace root.
Both guests rejected the global root placeholder and a same-device bind over
`cpu.stat`.

All 13 reader, 81 Activity integration and 16 lifetime cases passed. The
desktop checks covered all six languages, measured zero, sub-centisecond
times, missing and malformed fields, and zero retained heap bytes over
24 live Groups refreshes.

The post-commit hook published the AArch64 build from `1602fe4b0`.
The host sync endpoint returned matching executable bytes and version
`1242166480 18441376`. The executable contains both new labels and has
SHA-256 `cde41d972e064ad6286620b761a01fb408baadb335ef956420938eaf96274236`.
Publication verification ended at the host sync endpoint.

The source patch, kernel pins, native logs, full guest workspaces and served
app are retained in `~/.local/state/vinix/section18-group-cpu-split.4wgKiZ`.
The verified sibling `.inventory.json` has SHA-256
`e7211755812bb72ed2e101ba4e67548e434d0979faf466fda1c8e763fcb436b8`.

### Group memory charge qualification

Revision `53fc96e6c` passed on AArch64 HVF and x86-64 TCG with the retained
kernels from the live count qualification. In each guest a descendant
committed 4 MiB of anonymous memory, and its charge and its ancestor's charge
grew and fell after exit. UID 1000 could read the snapshot at its real
cgroup namespace root. The reader refused a same-device bind substitute and
reused closed subscription slots across 129 sequential reads.

The native suite passed 81 integration and 16 lifetime cases, including
malformed snapshots, zero charges, both display labels and zero retained
bytes across 24 live Groups refreshes. The standard app hook published the
static AArch64 executable with SHA-256
`353678fb0205a3d0f6da0548d933911df83bc70242a2eaa366fc380979dfb074`.

The source patch, kernel digests, complete guest workspaces, host checks
and published app are in
`~/.local/state/vinix/section18-activity-group-memory/activity-group-memory.tar.zst`.
Its SHA-256 is `cbbbaf1ece98233bbde1dfee78bc60830cbbc6b39a18fce1cc860ec899e5c11e`.
The decoded archive matched the original bytes, paths, modes, types and
link targets.

### Group peak charged memory qualification

Revision `c4d4bae2f` passed `process-counts` on AArch64 HVF and x86-64 TCG
with fresh isolated kernels. On each guest a descendant committed 4 MiB
of anonymous memory. The leaf and ancestor peaks rose and stayed readable
after the current charge dropped on exit. The global root had no pressure
snapshot. UID 1000 could read its real namespace root peak. A same-device
bind over `resource.pressure` was refused, and two consecutive batches of
1,000 reads including pressure snapshots kept all slab classes flat. Both
architectures also passed the existing `pollasync` readiness regression.

All 14 reader, 81 Activity integration and 16 lifetime cases passed. The
desktop checks covered zero, older kernels, invalid values, verified identity,
all six desktop languages and zero retained bytes over 24 live refreshes.

The post-commit hook built and published the AArch64 application from
`c4d4bae2f`. The host package endpoint returned the exact binary and gave
version `3885143696 18442352`. The binary SHA-256 is
`24873d42297785c155fe8fa281e628adf7ac9d7e7abaa194eb7d5f619eb6afbf`.
The graphical guest also installed these exact bytes through the normal
sync service. [Live installation qualification](live-sync/README.md)

The source patch, kernel binaries, guest workspaces, native logs and
published application are in
`~/.local/state/vinix/section18-group-memory-peak.47dDdq`. The verified
sibling `.inventory.json` has SHA-256
`6b7a69d24eccc370590f2e0e98551eb5edd9b91b33595711554b7b6e6cf53cb4`.

### Group charged-memory breakdown qualification

Revision `d52f1d586` passed the process-counts guest on AArch64 HVF and
x86-64 TCG with the retained `14021c7db` kernels. A held 4 MiB mapping
increased anonymous charge in the leaf and its ancestor, with nonzero kernel
reservations on both. The leaf's anonymous charge returned to zero after exit.
A same-device bind was refused for both a fresh read and cache verification.
The ordinary account read both fields at its cgroup namespace root.

The final 32-read means were 0.25 ms on AArch64 and 20.53 ms on x86-64.
Earlier x86-64 replays under host load averaged 33.32 to 67.80 ms per read.
Activity Monitor budgets one `memory.stat` read per refresh. With multiple
visible groups, each group updates once per pass through the visible groups.
The native fixture checked invalidation on viewport changes, count-file
identity replacement and a substituted control. It retained zero heap bytes
after 24 sampling and drawing cycles. All 18 reader, 81 integration and
16 lifetime and heap cases passed, including labels in all six desktop
languages.

The standard hook archived `d52f1d586` and published AArch64 version
`3384557040 18458576`. The isolated production desktop installed the exact
binary with the expected mode and owner and retained the packaged desktop.
The read-back SHA-256 was
`248a94ddbf5a91eeab7d2aee4b9265c8c5b263c4c461be6b91fd6bbc1488561a`.

The archive is
`~/.local/state/vinix/section18-group-memory-breakdown.k7FiTl.tar.gz`
with SHA-256 `29022f9d4cd8d6e8855f8eda6c48615c9edcad447915b994ff1bdff4d9ac121c`.
The verified restoration matched all 3,159 typed entries and hard-link
groups in the retained source patch, guest workspaces, logs, and package.

### Group disk I/O qualification

Revision `b727dd448` passed on AArch64 HVF and x86-64 TCG with the retained
cgroup kernels from `ad2b8822b`. Each descendant read 4 KiB from one identified
disk and wrote 4 KiB to another. The descendant and its ancestor retained
both exact totals after exit. The host checked the stored marker and the
unchanged read disk. UID 1000 read the totals at its real group namespace
root. The reader distinguished an idle group from the global root and
refused a same-device bind over `io.stat`. Kernel slab classes stayed flat
across two consecutive batches of 1,000 count, identity and disk-stat reads.

The native desktop runner passed 81 integration and 16 lifetime cases,
including translated labels and zero retained bytes over 24 live Groups
refreshes. Three reader tests checked aggregation across the full 32-device
limit, malformed records, overflow and the descriptor's device identity.
The normal post-commit hook published the static AArch64 application with
SHA-256 `bdf974f2ab2c040b91cf24b822c061332f80843ef1da307fb7803fe7c6aaa2df`.

The retained archive includes the scoped patch, guest workspaces, host logs,
kernel digests and published application. It is at
`~/.local/state/vinix/section18-activity-group-disk/activity-group-disk.tar.zst`
with SHA-256 `44e1fc48a044d7e4403b709fd584c465702849580719dfe87d248e3cb3958600`.
The decoded archive matched the original bytes, paths, modes, types and
link targets.

### Group disk operation count qualification

Revision `a733a3ce5` passed the `process-counts` fixture on AArch64 HVF and
x86-64 TCG with the retained `ad2b8822b` kernels. The descendant and ancestor
each retained 4 KiB read, 4 KiB written, one completed read and one completed
write after the descendant exited. UID 1000 read the totals at its group
namespace root. Both guests also checked idle zeroes and same-device bind
refusal, and initiated their own shutdown.

The three native reader tests, 81 Activity integration cases and 16 heap
and lifetime cases passed. The Groups tests checked translated labels in
all six desktop languages and zero retained bytes across 24 live refreshes.
The standard post-commit publisher installed the static AArch64 build in
the host sync store. Its version marker `3500008717 18429608` matched the
read-back executable with SHA-256
`a14dff7f70482684a64f703fc06b2c4306fe81e74c870702b75ae32e23a9b192`.

The source patch, full guest workspaces, native logs and published app are
in `~/.local/state/vinix/section18-group-io-ops.GIDBVb`. The verified sibling
`.inventory.json` has SHA-256
`61ce4b224fec03ccdc958155a12e46a7b96f2603b1c4ff2d2fb51cc55d548870`.

### Group disk throughput qualification

Revision `ae1bd7ea9` shows hierarchical disk read and write rates using
consecutive verified `io.stat` observations and monotonic elapsed time.
The 19 native reader, 82 Activity integration and 16 heap and lifetime
cases passed. They covered uneven intervals, measured zero, missing or
recreated groups, counter rollback, reentry into Groups, large counters and
all six desktop languages. The lifetime check retained zero bytes across
24 live refreshes. An unchanged rerun passed the existing suspend/resume
test after the first run observed a normal child exit while waiting for it
to stop.

The focused `disk-throughput` fixture passed on AArch64 HVF and x86-64 TCG
with the retained `14021c7db` kernels. Both guests observed equal positive
rates for a 4 KiB read and a 4 KiB write, followed by measured zero. The
host verified the write and the unchanged input disk, and both guests shut
themselves down. The full `process-counts` fixture also passed on AArch64.
The first x86-64 full run passed the disk checks and reached its deadline
during the retention batches. A longer run passed the disk and retention
checks, then an existing namespace child exited with status 1. The third
run reported a change in the held leaf's memory breakdown before it reached
the disk checks. A retained pre-change run with the same x86-64 kernel
passed the full fixture, including the namespace checks.

The standard hook published the static AArch64 app from the exact revision
with version marker `2209123598 18463136`. An isolated guest booted its packaged
Activity Monitor and installed the update as UID 0 with mode `0755`. It
verified the version marker, the unchanged packaged desktop executable
and the exact Activity Monitor SHA-256
`9d5d797e66ea07ab1332116b81cf90896cc79a02fa46b81ac4e105e8bcdb1023`,
then shut itself down.

The source and kernel pins, full and focused scenario records, native logs,
published app and isolated guest record are in
`~/.local/state/vinix/section18-group-disk-rates.ENJ7Gr.tar.gz` with SHA-256
`7192c6027c7321806fb98a78920aa0f525b85235d22ac4dc75452661c6a22814`.
Restoration verified 3,307 entries, including file contents, paths, modes,
ownership, symlinks and hardlinks.

### Group disk operation rate qualification

Revision `b995d1385` passed four native reader test files, 100 Activity Monitor
integration cases, and 16 lifetime and heap cases. The Groups view showed
fractional operation rates, measured zero and an unavailable interval after
controller loss, group replacement or counter rollback. The translated labels
passed the six-language font and width checks. Twenty-four sampling and drawing
cycles retained zero heap bytes.

The focused `disk-throughput` fixture passed on AArch64 HVF in 6.1 seconds and
x86-64 TCG in 27.1 seconds using the retained `14021c7db` kernels. The verified
operation rates matched one completed read and one completed write divided by
the measured interval. Both rates returned to zero in the following idle
interval. The host verified the expected write and unchanged input disk.

The standard hook published AArch64 version `2257670858 18540248` from the
exact feature revision. The stock host package server returned the published
executable and version byte for byte. An isolated AArch64 HVF desktop guest
installed that build in 13.6 seconds. It verified the version, ownership,
mode, executable SHA-256
`476c097fb6545bea61f0a80689dcabbeecb1e74fd2a0a4704c0eaf8715c229b7`,
and unchanged packaged desktop. QMP recorded guest-initiated shutdown.

The source, logs, linked fixtures and published executable are in
`~/.local/state/vinix/section18-activity-group-iops.T419r5/group-disk-iops.tar.gz`.
Its SHA-256 is `dc34e1737c0e8d4631ba1f776c5f445f219d9fdfcf94019237d432b153b9ea81`.
The inventory SHA-256 is
`6e8d997af3f2552424dc3e7436472842e2d5194ee141265bbb3b093d89d8a292`.
A fresh restoration matched the complete byte and metadata inventory.

### Group top disk device qualification

Revision `4039b99f0` passed four native reader test files, all 100 Activity
Monitor integration cases and all 16 lifetime and heap cases. The checks
covered separate read and write devices, numeric tie-breaking independent of
row order, measured zero, unavailable snapshots and all six label translations.
The Groups lifetime check retained zero bytes over 24 refreshes.

The focused `disk-throughput` fixture passed on AArch64 HVF in 5.7 seconds
and x86-64 TCG in 25.7 seconds using retained `14021c7db` kernels. Each guest
attributed the 4 KiB read and write to different devices in the leaf and
ancestor after the worker exited and refused the same-device bind replacement.
The host verified the expected write and the unchanged read disk. The x86-64
retry used APFS for its sparse boot template after HFS+ ran out of space.

The normal Activity Monitor commit hook published AArch64 version
`2524954595 18544128`. The stock host package server returned the exact
binary and version. In 11.8 seconds the isolated AArch64 HVF desktop fixture
installed the binary with SHA-256
`81d9e3f280041e86ccf4150b62a5a1d8281e47218481eb5613c9260107022ffe`.
The guest verified its version, mode and ownership and the unchanged
packaged desktop. QMP recorded guest-initiated shutdown.

The source, input pins, linked fixtures, logs and published executable are in
`~/.local/state/vinix/section18-activity-disk-devices.yKbDTU/disk-devices.tar.gz`.
The archive SHA-256 is
`a089d33c630e3ef2129b841a1fbb10e4a07e2ff4c3fd52bbd2b8f6f1e07a844a`.
Its inventory SHA-256 is
`daea5370c8cf163832c1cf0eee218945eb0cde7166f87927a924d38cc81177a9`.
A fresh restore matched the complete archive inventory.

### Group disk limit device qualification

Revision `6f76e8da0` passed on AArch64 HVF and x86-64 TCG with the retained
`ad2b8822b` cgroup kernels. Both guests saw the configured device count
change from 0 to 1 to 2 and back through 1 to 0. Two finite rates on one
device counted once. The parent kept one local device limit after the
descendant reached zero. Separate same-device binds over `io.max` and
`io.stat` were refused while the other control stayed readable, including
usage through the namespace-root detection path. UID 1000 read one limited
device at its real namespace root. Both guests kept slab classes flat over
two consecutive 1,000-read batches including a configured `io.max` and
initiated their own shutdown.

All 12 group reader, 81 Activity integration and 16 heap and lifetime cases
passed. The tests covered all six desktop languages, the new row in a narrow
scrolled Groups view and zero retained bytes over 24 refreshes. The standard
hook published the static AArch64 app from the feature revision. The host
package store served version marker `2621557967 18436640`, which matched the
served executable with SHA-256
`02c1e0cde7bca0055d00041ebfa459c43e7425c6701adb8887cfc762380dcca3`.
Publication verification ended at the host sync endpoint.

The source patch, kernel pins, guest workspaces, native logs and published
app are in `~/.local/state/vinix/section18-group-io-max.seiKzx`. The verified
sibling `.inventory.json` has SHA-256
`32f6de4ea916f11f82f35edf16aae8b1296bc91706ef2fed17be3460206197df`.

### Group pressure qualification

Revision `e8c865f6e` passed on AArch64 HVF and x86-64 TCG with the retained
cgroup kernels from `ad2b8822b`. In both guests, crossing and clearing
`memory.high` changed the memory state from normal to warning and back.
CPU throttle events increased from zero to seven on AArch64 and zero to
nine on x86-64. Disk throttle events increased from zero to one on both.
Both guests refused a same-device bind over the pressure file and let UID
1000 read a verified snapshot at its cgroup namespace root.

All 81 native integration cases and 16 lifetime cases passed. They covered
unavailable and malformed summaries, a measured zero, the critical label,
all six desktop languages and 24 Groups refreshes with no retained heap
allocations. The post-commit hook built and published the static AArch64 app
from the feature revision. Its SHA-256 is
`63283f3d04659daf08c3aedc4cda9abbbf02d039ddf0b2213cb9ae32d733f3d9`.

The guest and native logs, tested kernels and binaries, source patch and
published application are retained in
`~/.local/state/vinix/section18-activity-group-pressure.hAq32a`. The verified
sibling `.inventory.json` has SHA-256
`6101347352b0265016eeb2ed9cf28495f020b8ff7da86709be10a4615ec0b6a3`.

### Group CPU throttle time qualification

Revision `77a9703be` passed the `process-counts` fixture on AArch64 HVF and
x86-64 TCG with the retained `ad2b8822b` kernels. The verified counter grew
from zero to 670,334 and 748,719 microseconds, respectively, and remained
readable after the worker exited. The guests checked that the duration fit
the number of exhausted periods, that a real cgroup namespace root exposed
both CPU counters, and that the reader refused a same-device bind over
`cpu.stat` and the global root placeholder.

Both native controller test files, 81 Activity integration cases and 16
lifetime cases passed. The Groups fixture covered measured zero, very short
intervals, an older `cpu.stat` without the field, malformed counters and
all six translated labels. Sampling and drawing over 24 refreshes retained
zero bytes. The post-commit hook published the static AArch64 executable
with SHA-256 `76dd3325d2eabb47d9d03b5cd1c80eff5bbe9a2a195b62b5daf866243e8e04da`.

The guest workspaces, retained kernel digests, native logs, source patch and
published executable are in
`~/.local/state/vinix/section18-activity-group-throttle.2mzWFF`. The verified
sibling `.inventory.json` has SHA-256
`d84b3c190763ea0767d467ffebc037ea5f12362729f84c28d5180e07996360be`.

### Group CPU quota and period qualification

Revision `2289cb8b5` passed the `process-counts` fixture on AArch64 HVF
and x86-64 TCG with the retained `ad2b8822b` kernels. The reader reported a
quota of 1,000 microseconds in a 100,000-microsecond period, then an unlimited
quota with a 250,000-microsecond period. The fixture rejected a same-device bind over
`cpu.max`, checked the real cgroup namespace root and skipped the global
root placeholder.

Both native controller test files, 81 Activity integration cases and 16
lifetime cases passed. The Groups tests covered finite, unlimited, missing
and malformed controls, kept valid throttle data when `cpu.max` was
unavailable, and checked the two labels in all six desktop languages.
Repeated Groups refreshes retained zero heap bytes. The post-commit hook
published the static AArch64 application with SHA-256
`38eb232349384d022df708ba0ed29e74331b5acf0d7f819d3d8e8579fadd4cd4`.

The source patch, guest workspace, native logs, retained kernel pins and
published executable are in
`~/.local/state/vinix/section18-activity-group-cpu-max.tpxmOQ`. The verified
sibling `.inventory.json` has SHA-256
`da01813894a79bfb03170c6bcf9372520e14cb674008458df924f67207d98000`.

The x86-64 replay used a private APFS RAM disk for build scratch after the
host volume ran out of space during ISO assembly. The compiled guest fixture,
logs and input pins are in
`~/.local/state/vinix/section18-activity-group-cpu-max-x86.CdibmW`. The runner
discarded passing boot media with `--failures-only`. The verified sibling
`.inventory.json` has SHA-256
`c5112704d46bebb1862c3d5d1e84aa102f15b23251223d49e03c99c523e9a691`.

### Group CPU periods elapsed qualification

Revision `43d33859b` passed `process-counts` on AArch64 HVF and x86-64 TCG
with the retained kernels from the peak-memory qualification. Both guests
read zero in a fresh group. The finite leaf advanced to six and eight
periods, respectively, and both unlimited ancestors advanced. The leaf
kept its count after worker exit and reconfiguration. UID 1000 could read
the count at its cgroup namespace root. Both guests refused the global
root placeholder and a same-device bind over `cpu.stat`.

All 15 native reader cases, 81 desktop integration cases and 16 lifetime
cases passed. The desktop checked the elapsed count in a narrow Groups
view and all six languages. The parser covered missing, malformed,
incomplete, duplicate and overflowing fields. Repeated Groups sampling
and drawing retained zero heap bytes.

The normal hook published the AArch64 binary with SHA-256
`d04cbe2e08405337914f012844792dbcc5ead2cca29c1adc058d652734527ef6`.
The [live install fixture](live-sync/README.md) verified that the graphical
guest installed the exact binary with version `4085507745 18443456` after
entering graphics mode and then shut down from the guest.

The source patch, kernel pins, guest workspaces, published application and
logs are in `~/.local/state/vinix/section18-cpu-periods.iqz3pH`. The verified
sibling `.inventory.json` has SHA-256
`bdf1d3d18ae8c77608cc29797a214f50811a4f89c892ab6974b2a7320e450d2f`.

### Group memory limit and event qualification

Revision `297b85870` passed on AArch64 HVF and x86-64 TCG with the pinned
`ad2b8822b` kernels. The guest ran a worker across `memory.high`, then
verified the kernel killed it after a cut to `memory.max`. It checked the
finite and unlimited settings, the separate counters and preservation of
events after restoring unlimited settings. The leaf's hard-limit event
left the ancestor's counter at its previous value. UID 1000 read the
controls at a real cgroup namespace root, and the reader refused a
same-device bind over the shared pressure file.

The native suite passed 81 integration and 16 lifetime and heap checks,
including all six desktop languages, malformed and substituted control
data, and zero retained bytes over 24 Groups refreshes. The standard
hook published the static AArch64 Activity Monitor binary with SHA-256
`5c5b85cd0dc21235100eb1de760b7e47ad20516b921574030b6c986cb583d2f5`.

The source patch, kernel and binary pins, guest evidence and native logs
are in `~/.local/state/vinix/section18-group-mem.iZeVyO`. The verified
sibling inventory has SHA-256
`04df5d7a871c5923506f4f1d53f6003d6a1b166a2af96cb1718b58e7d0110d85`.

### Group memory OOM qualification

Revision `db6f54c63` passed on AArch64 HVF and x86-64 TCG with the retained
`ad2b8822b` cgroup kernels. Both guests measured zero events and targets
before enforcement. A single process killed by the leaf limit left one
event and one target after exit and limit reset, with zeroes at the
ancestor. With `memory.oom.group=1`, one event selected two processes.
The global root showed unavailable counters, UID 1000 could read its real
namespace root and the reader refused a same-device bind. Two consecutive
1,000-read batches including `memory.events` kept slab classes flat. Both
guests shut down on their own.

All eight group reader cases, 81 Activity integration cases and 16 heap and
lifetime cases passed. The tests checked both labels in all six desktop
languages, a narrow scrolled Groups view and zero retained bytes over 24
Groups refreshes. The standard hook published the static AArch64 app from
the feature revision. The version marker `2940842753 18431176` matched the
checksum of the executable served by the host package store. The
read-back binary has SHA-256
`f8e6e7bc0648edadc8a43cec7c9ef69b11104d68f3a01eb7f3bbff268a691d36`.
Publication verification ended at the host sync endpoint.

The source patch, kernel pins, guest workspaces, native logs and published
app are in `~/.local/state/vinix/section18-group-oom.e3gE9k`. The verified
sibling `.inventory.json` has SHA-256
`a40d012a87e1afa8af257bb46ae99a6670482383dae18eec8cb6410caca23ef6`.

### Group OOM policy qualification

Revision `8cc198f99` passed on AArch64 HVF and x86-64 TCG with the retained
`ad2b8822b` cgroup kernels. Both guests read the default `0` policy and
confirmed an invalid write preserved it. The default policy recorded one
event and one target for the leaf workload. With policy `1`, one event
selected both processes. Restoring `0` kept those counters. The reader
refused same-device binds over either OOM control while the other remained
readable. The global root had no setting and UID 1000 read policy `1` at its
real namespace root. Two consecutive 1,000-read batches including both OOM
controls kept slab classes flat. Both guests initiated their shutdown.

All nine group reader cases, 81 Activity integration cases and 16 heap and
lifetime cases passed. The tests covered the label and both values in six
desktop languages, narrow and empty Groups layouts, and zero retained
bytes over 24 Groups refreshes. The standard hook published the static
AArch64 app from the feature revision. The host package store's version
marker `1447360500 18433448` matched the served executable, with SHA-256
`e6fbf2176d82a4bd7406d58bf6cc0e7b2b7193ed94ea50c1280b2c3d6781b378`.
Publication verification ended at the host sync endpoint.

The source patch, kernel pins, guest workspaces, native logs and published
app are in `~/.local/state/vinix/section18-group-oom-policy.NcLeOl`. The
verified sibling `.inventory.json` has SHA-256
`45a91503750c985beaf2c849b284ea897b456781029bedbe59ad8f0bd81d793a`.

### Group swap qualification

Revision `c8e262fc1` passed the `process-counts` fixture on AArch64 HVF
and x86-64 TCG with the retained `ad2b8822b` kernels. A 256 KiB pageout
charged the leaf and its ancestor. Unmapping released both charges.
The fixtures verified zero, finite and unlimited local limits, refused
separate same-device binds over both files, skipped the global root scan
and allowed UID 1000 to read the real group at its namespace root.

All 81 native integration and 16 lifetime and heap cases passed, including
the six desktop languages and zero retained bytes across 24 Groups
refreshes. After the host linker ran out of disk space, the last two heap
suites passed with the same build flags on private RAM-backed scratch.

The post-commit hook built the static AArch64 app. The guest-sync store
ran out of disk space during the first two copies. Once space recovered,
the standard publisher built revision `fd618d0c2` and replaced the host
store executable and version marker. A loopback production package server
returned the exact binary and its matching checksum marker. This verified
the host publication and download endpoints.

The original candidate, published executable and publication checks are
in `~/.local/state/vinix/section18-activity-swap-publication.tut86w`. Both
compressed executables restored byte for byte. The verified sibling
`.inventory.json` has SHA-256
`d6e798a3671ded1f8609d36020e027f61614e47758807c8410079988a5cf5cd3`.

The tested source, guest fixture binaries and logs are retained in
`~/.local/state/vinix/section18-activity-group-swap.YOP7hA`. The verified
sibling `.inventory.json` has SHA-256
`c141ef67c865b7ea5b2d37d68a76e8cfae8bdb93295a9c96e09e91a165c72c08`.

### Group swap limit denials qualification

Revision `f90dcd161` passed `process-counts` on AArch64 HVF and x86-64 TCG
with the retained kernels from the peak-memory qualification. Both guests
read zero before the swap workload. With one limit set to zero at a time,
the leaf and ancestor each kept 16 denials on AArch64 and 64 on x86-64.
The counts survived worker exit, limit changes and a subsequent successful
pageout. Both guests refused a same-device bind over `resource.pressure`
and let UID 1000 read the counter at its cgroup namespace root.

All 16 native reader cases, 81 desktop integration cases and 16 lifetime
and heap cases passed. The desktop checks covered zero, missing and
unverified counters, all six languages at the narrow Groups width and
zero retained heap bytes across 24 sampling and drawing cycles.

The normal post-commit hook published the AArch64 app with SHA-256
`bf85be4175b8c80a5d535a5e2377ddeaf7b710a88f71b90513232d0a9d24e176`.
The [live install fixture](live-sync/README.md) verified installation of
that exact binary and version `1610409346 18444376` after the guest entered
graphics mode. It also verified root ownership, executable mode, the
original desktop checksum and guest shutdown.

The tested source patch, kernel pins, guest workspaces, published app and
logs are in `~/.local/state/vinix/section18-group-swap-denials.tetpzU`.
The verified sibling `.inventory.json` has SHA-256
`4035a02017ec8d049b6e149db5bebec44be4f5b9a79f99e1a7774deafa5b609f`.

### Group descendant count qualification

Revision `64b21948c` passed `process-counts` on AArch64 HVF and x86-64 TCG
with the retained peak-memory kernels. Creating and removing an empty
nested group changed the leaf count from zero to one and back. The
ancestor and global root tracked the same changes. Both guests let UID
1000 read its cgroup namespace root, refused a same-device bind over
`cgroup.stat` and kept slab classes flat during repeated topology reads.

The native suite passed 16 reader, 81 integration and 16 lifetime and
heap checks. It checked zero, unavailable and malformed group totals,
all six desktop languages at the narrow Groups width, and zero retained
heap bytes over 24 Groups sampling and drawing cycles.

The normal hook published the exact feature build with version
`1485130876 18445352` and SHA-256
`8415445a6ea7a329a2082217fce27298cad8c891fb764e901f9c44088a8b0194`.
The [live install fixture](live-sync/README.md) verified that the AArch64
graphics guest installed those exact bytes with root ownership and
executable mode. The packaged desktop kept its checksum, and QMP recorded
guest-initiated shutdown.

The verified archive contains the tested source patch, input checksums,
native logs, guest workspaces and published binary. It is
`~/.local/state/vinix/section18-group-descendants.RzBgyF.tar.gz` with
SHA-256 `e3c19c1d1a6418f99dbc19b5f03be35aaa3da533e7063528eaf21d5111631784`.

### Group topology limits qualification

Revision `55f2d56ba` passed the complete `process-counts` fixture with the
retained peak-memory kernels on AArch64 HVF and x86-64 TCG. Both guests
read zero, finite and unlimited values. Zero limits at the leaf and tighter
limits at an ancestor blocked group creation. Relaxing each limit admitted
the same creation. UID 1000 read both controls at its cgroup namespace root.
Each same-device bind was refused while the other control remained readable.
Two consecutive batches of 1,000 reads kept the measured slab classes flat.

The native suites passed 16 reader, 81 integration and 16 lifetime and
heap checks. They covered zero, unlimited and unavailable values, malformed
controls, and all six desktop languages in the narrow Groups layout.
Repeated Groups sampling and drawing retained zero heap bytes.

The standard hook published version `304210410 18447512` with SHA-256
`5326bfeec8a86fd32f52046e72f36f2b5190626bb1d2d49fc324a7500561599d`.
The [live install fixture](live-sync/README.md) verified that the AArch64
graphics guest installed the exact executable and version with the expected
ownership and mode. The packaged desktop kept its checksum, and QMP recorded
guest-initiated shutdown.

The verified archive contains the source patch, input pins, native logs,
guest workspaces and published executable. It is
`~/.local/state/vinix/section18-group-topology-limits.zJRAxU.tar.gz` with
SHA-256 `a24d6d06518373638677cede5da53d8989bf3f40503bb5663c13c3b698dcf8e2`.

### Group local freeze qualification

Revision `1a26a7711` passed the complete `process-counts` fixture with
the retained peak-memory kernels on AArch64 HVF and x86-64 TCG. The guests
read the local setting through freeze and thaw, including a descendant
that read off while its ancestor froze it. Both refused a same-device
bind over `cgroup.freeze`, verified UID 1000 read access at its cgroup
namespace root, and included the control in two consecutive 1,000-read
batches with flat slab counts.

All 16 native reader, 81 integration and 16 lifetime and heap checks
passed. The Groups tests covered on, off, unavailable, malformed values
and symlink refusal. They also checked all six desktop languages at the
narrow width and measured zero retained bytes across repeated Groups
sampling and drawing.

The standard hook published version `880802796 18449280` with SHA-256
`f124aa03843311181c0a31532ccfb3c4609570eea0dad1707c2abfb3b03a5b74`.
The [live install fixture](live-sync/README.md) verified that an AArch64
graphics guest installed the exact executable and version with the expected
ownership and mode. The packaged desktop kept its checksum, and QMP recorded
guest-initiated shutdown.

The verified archive contains the source patch, input pins, native logs,
guest workspaces and published executable. It is
`~/.local/state/vinix/section18-group-freeze.pmUStB.tar.gz` with SHA-256
`8c9300de520285c6e8ee23fc84c025acc0b763c2a37afe2c6049eb531c6e3565`.

### Group effective freeze qualification

Revision `6cf81e92d` passed the complete `process-counts` fixture on
AArch64 HVF and x86-64 TCG with the retained peak-memory kernels. Both
guests verified thaw, direct freeze and an ancestor freeze that leaves
the descendant's local setting off. Each rejected a same-device bind
over either freeze file and kept the other file readable. UID 1000 read
the effective state at its namespace root. Two consecutive batches of
1,000 repeated controller reads kept all slab classes flat.

All 17 native reader, 81 integration and 16 lifetime and heap checks
passed. They covered missing, malformed and substituted event snapshots,
all six desktop languages in the narrow layout, and zero retained bytes
across repeated Groups sampling and drawing. The sampling fixture checked
that a visible card skips the extra read when its freeze fields are off
screen, then reads the value for fields that scroll into the viewport.

Over 200 verified reads, `cgroup.events` averaged 0.60 ms in AArch64 HVF
and 14.05 ms in x86-64 TCG under the host load of those runs. The comparable
`cgroup.freeze` means were 0.018 ms and 0.226 ms. A viewport up to 755
pixels high can show at most one freeze field. The 8,192-pixel window
surface cap allows up to eleven, which projects to about 155 ms of read
time per refresh at the observed x86-64 TCG mean. An effective freeze
field receives its value on the next one-second refresh after scrolling.

The standard hook built the exact source revision and published version
`3090679152 18453192` with SHA-256
`1f9d4c2fcd2d1a8ac14400f545bbd2b8cfa09e263d86b4268dea66ea838a0942`.
The [live install fixture](live-sync/README.md) verified that the AArch64
graphics guest installed the published bytes and version with the expected
ownership and permissions. The packaged desktop kept its checksum and QMP
recorded guest-initiated shutdown.

The archive contains the committed patch, input pins, native logs, guest
workspaces and published executable. It is
`~/.local/state/vinix/section18-effective-freeze.A6EMZs.tar.gz` with SHA-256
`6c110849477b122265a9982eefb361dc30763dc37166bca7bbc50ba3016ee9fd`.
The sibling `.restoration-audit` compared all 3,170 entries in the restored
workspace with the originals and verified the hard links.

### Group population qualification

Revision `567be6312` passed the full `process-counts` fixture on AArch64
HVF and x86-64 TCG using the retained `14021c7db` kernels. Both guests
verified the empty, populated and empty sequence as a process entered a
descendant and then moved to a sibling branch. Both rejected a same-device
bind over `cgroup.events` and read population at the cgroup namespace root
as UID 1000. Two consecutive batches of 1,000 repeated controller reads
kept all slab classes flat.

All 20 native controller, 82 integration and 16 lifetime and heap checks
passed. They covered verification, malformed fields, all six desktop
languages, the narrow layout and viewport-gated reads. The normal
post-commit hook published AArch64 version `1833701981 18464480` with
SHA-256 `d816fdad7925bcbde522a59f3774b5621248eb2ca65ec5db63017e2e47e1141b`.
The retained executable and version marker matched the host store.

The [live installation replay](live-sync/README.md#group-population-build)
verified the same published executable and version in an isolated AArch64
desktop guest.

The source patch, build pins, native logs, guest workspaces and published
executable matched `~/.local/state/vinix/section18-activity-population.MmBton.tar.gz`.
Its SHA-256 is `f647efc82da62559143abe91b126d90e3e5035ff1ecc4dc6f3f4ada273dd399a`.

### Configured cpuset qualification

Revision `532c93092` passed the full `process-counts` fixture on AArch64 HVF
and x86-64 TCG with the retained `14021c7db` kernels. The guests verified
unset local controls, explicitly selected ID zero, the effective selections
inherited from an ancestor, and independent refusal of same-device binds
over either configured control. An ordinary user could read both controls
at its cgroup namespace root.

All 24 native reader tests, 100 Activity integration tests, and 16 lifetime
and heap tests passed. The scrolled fixture checked that only visible rows
across three groups read the configured controls and retained zero heap bytes.
The label fixture covered all six desktop languages. The Japanese
inherited label uses glyphs available in the shipped font atlas.

The normal post-commit hook published AArch64 version `541990304 18532184`.
An isolated desktop guest installed those exact bytes and verified the
version, file mode and ownership, and its packaged desktop checksum. QMP
recorded a guest-initiated shutdown. The installed executable's SHA-256 is
`b866d24c5ee8761bbf902610e39826a91952d88ce750e6561c7574be2387595f`.

The complete retained source patch, native results, kernel pins, guest
workspaces and published binary matched
`~/.local/state/vinix/section18-activity-configured-cpuset.oGBNhb.tar.gz`.
Its SHA-256 is
`c2ffb51fb60a0da239c683479680acf211c0d703bfec7e3f8eacc10f5286aa66`.

### Effective cpuset qualification

Revision `403c62b7e` passed the complete `process-counts` fixture on AArch64
HVF and x86-64 TCG with the retained `14021c7db` kernels. Both guests checked
inherited CPU and memory-node lists, a local CPU override and independent
same-device bind refusal. UID 1000 read both lists at its cgroup namespace
root. Two consecutive batches of 1,000 reads including both files left the
kernel slab classes flat.

The first two x86-64 runs passed the new inheritance and bind checks, then
hit the held memory workload's stability assertion. The successful replay
waited for the worker to close its readiness pipe before comparing all 32
memory samples.

All 22 native reader tests, 83 integration tests and 16 lifetime and heap
tests passed. They covered ID zero, empty and unavailable lists, independent
visible-row sampling, tooltip text and all six desktop languages.

The post-commit hook published AArch64 version `4276380059 18473208`.
The stored executable matched SHA-256
`91abeba30a2cf2e8354799dcbceecf8dd666da2628c7c6f886d2a548e5f598cf`.
The [live installation replay](live-sync/README.md#effective-cpuset-build)
verified the same executable and version in an isolated AArch64 desktop guest.

The source patch, input pins, native logs, guest workspaces and published
executable matched `~/.local/state/vinix/section18-activity-cpusets.jmrxXU.tar.gz`.
Its SHA-256 is `c4b8fe51f89dba40704047dda6c9060fb616824eb23d357d5f98f864c74af0fe`.

### Group controller lists qualification

Revision `33a4405c7` passed the full `process-counts` fixture on AArch64
HVF and x86-64 TCG using the retained `14021c7db` kernels. Both guests
observed available controllers change when a parent enabled and removed
them. Each list rejected a same-device bind over its own control file
while the other remained readable. UID 1000 read both lists at its cgroup
namespace root. Two consecutive batches of 1,000 reads including both
files kept all kernel slab classes flat.

All 21 native controller, 83 integration, and 16 lifetime and heap checks
passed. The app checks covered empty and unavailable values, both rows
at narrow width, all six desktop languages, and independent polling as
each row scrolled into view.

The normal post-commit hook published AArch64 version
`2084082637 18468208` with executable SHA-256
`ee463cd71d13baa6707310e3ba41b143a020fa0136073b0079a6f7b94b763800`.
The retained executable and version matched the standard host store.

The [live installation replay](live-sync/README.md#group-controller-lists-build)
verified the same executable and version in an isolated AArch64 desktop
guest.

The source patch, build pins, native and guest logs, and published files
matched `~/.local/state/vinix/section18-activity-controllers.RXtIuF.tar.gz`.
Its SHA-256 is `29b273fdc3a30988e68e6eb25be7cc006769439cc7da33fd46e30cbcc671930e`.

### Group disk limit types qualification

Revision `7664db5c6` passed the complete `process-counts` fixture on AArch64
HVF and x86-64 TCG with the retained peak-memory kernels. Both guests checked
byte-only, operation-only, combined and empty local limits, including a child
with no configured limits while its parent kept an operation limit. Both
refused a same-device bind over `io.max`, kept disk usage available and let
UID 1000 read the configured rates at its cgroup namespace root. All slab
classes stayed flat across two batches of 1,000 retained-control read cycles.
The final fixture sets each device's rates independently of enumeration.

All 16 native reader, 81 integration and 16 lifetime and heap checks passed.
The Groups tests distinguished unavailable controls from an empty control,
verified glyphs and column widths in all six desktop languages, and measured
zero retained bytes across repeated sampling and drawing.

The standard hook published version `3454935322 18451768` with SHA-256
`75ae76df6a656436b10682f0526ef346bdf0756bb239aae869438dcb20c52b7f`.
The [live install fixture](live-sync/README.md) verified that the AArch64
graphics guest installed the exact executable and version with the expected
ownership and permissions. The packaged desktop kept its checksum, and QMP
recorded guest-initiated shutdown.

The evidence archive contains the committed patch, input pins, native logs,
guest workspaces and published executable. It is
`~/.local/state/vinix/section18-group-io-limit-types.xdNR5P.tar.gz` with SHA-256
`8a6998a79291fca3059b14588d039eabe8ecab3be7eaa54db165841d475ba98e`.
The sibling `.restoration-audit` compares the complete extraction with the
original workspace, including hard-link groups.

### Group task and limit qualification

Revision `d1e72787d` passed with the retained cgroup kernels from
`ad2b8822b` in AArch64 HVF and x86-64 TCG guests. Both guests measured
hierarchical task counts through migration and thread exit, read finite,
zero and unlimited limits, and refused separate same-device binds over
the task and limit files. UID 1000 read the controls at a real group
namespace root. Two consecutive 1,000-read batches kept all kernel slab
classes flat on each architecture.

The native desktop runner passed all 81 integration and 16 lifetime
cases. It checked missing, malformed and replaced controls, all six
desktop languages, and zero retained bytes across 24 Groups refreshes.
The standard hook published the static AArch64 Activity Monitor binary
with SHA-256
`bec7376a1cc8cc588c1e2576577ac74505a8ef68cb57a6e42bf747be9dd5c80b`.

The source patch, tested kernels, guest workspaces, native logs and
published binary are retained in
`~/.local/state/vinix/section18-activity-group-tasks.ws6QQx`.
The verified sibling `.inventory.json` has SHA-256
`36f599148659202d741c1e6ea3be81348f3a906385494db1ac8b983175fe2787`.

### Group task peak and denial qualification

Revision `06b39eb3b` passed on AArch64 HVF and x86-64 TCG with the
pinned `ad2b8822b` kernels. A blocked descendant admission raised the
limiting ancestor's counter. The descendant's counter stayed at zero.
Both guests verified a retained peak after migration and exit, rejected
same-device binds over all four task controls, and read their namespace
root as UID 1000. Two consecutive 1,000-read batches left all slab classes
unchanged on each architecture.

The 81 native integration and 16 lifetime and heap checks passed,
including all six desktop languages and zero retained bytes across
24 Groups refreshes. The commit hook published the static AArch64 app
with SHA-256
`68be0e384ff26d52ce5f8a8fecdf9fd26ca2f71b38dbf4a25e6e8c3ce30217a6`.

The source patch, kernel and test binary pins, published app, and logs
are in `~/.local/state/vinix/section18-group-denials.QuPOl4`.
The verified sibling `.inventory.json` has SHA-256
`247f3d45b18236666995c930110a8532247079ea98850a1cc45b97ce1685e86e`.

### Activity heap fixtures

Revision `844c97f4b` gives the Startup Apps and preference heap fixtures
explicit ownership of their test objects. The earlier generated C put two
3,752-byte Startup Apps models on the heap per iteration and one 115,384-byte
Activity app object per fixture instance. The measured retention matched
those allocations. The fixtures now release each object after closing its
internal state.

The stock host runner passed all 77 integration cases, four Activity lifetime
cases, six Resources and Startup Apps heap cases, and five preferences and
history heap cases. The formerly failing cases retained zero bytes with their
original assertions and iteration counts.

The post-commit hook rebuilt the static AArch64 app and published it to the
guest-sync store. The executable, generated baseline C, logs, and test patch
are under `~/.local/state/vinix/activity-memory-20261201.mRbMCj`. The checked
inventory receipt beside that directory has SHA-256
`a4948b7f5fdcde9bc6572d2b236d4b854b801172717c1e87329d2cab324eadf8`.

## Private resource history

**Keep resource history** opts the account into retaining up to 60 aggregate
CPU, memory, disk and network samples across app launches. The Activity Monitor
window checkpoints its live samples every 15 seconds and on a normal close.
While the app is closed, the signed-in account's session broker records one
aggregate sample every 15 seconds. An existing history opt-in also enables
this collection. The broker stops at session shutdown. **Stop keeping history**
removes the archive and stops recording. **Clear history** removes the saved
points and keeps the opt-in active.

The broker skips its checkpoint when a window holds the history writer lock.
A newly opened window retries if it encounters an active checkpoint. Chart
restore requires a sample no more than five minutes old. Rates use fresh
cumulative counters after a writer handoff, and an explicit gap separates
the new samples from the prior ones.

`desktop/tools/test-activity.sh` includes `tests/activity_resource_history_test.v`.
It checks bounded numeric records, expiry, chart gaps, opt-in and clear/disable,
owner-only file modes, alias refusal and a second app instance's inability to
overwrite an active writer's archive. The archive uses a mode 0700
`.vinix-activity-history` directory in the owning account's home. Its binary
`samples.v1` file is mode 0600.

The collector tests exercise opt-in and disable, writer handoff, all six
aggregate counters, expiry, and clock rollback. Run the heap check with
the production collector and ownership rules.

```sh
v -cc clang -gc none -manualfree -d track_heap -stats desktop/activityhistory/collector_test.v
```

The closed-history QEMU fixture starts `vinix-session` under UID 1000, opts in
to the same archive format, receives two actual CPU and memory checkpoints,
and closes the session control channel to verify broker shutdown.

```sh
v -path '@vlib|@vmodules|tests/hardware-platform' run tests/activity-monitor/closed-history/run.v \
  --arch aarch64 --kernel /path/to/vinix --state-dir /path/to/new-state
```

Use `--arch x86_64` with a matching kernel for the other guest.

### Closed-window collection qualification

Revision `e13838a87` passed on AArch64 HVF and x86-64 TCG. Both guests ran the
session broker as UID 1000 and verified opt-in, two real CPU and memory
checkpoints, and shutdown after closing the inherited control channel.
The headless desktop passed 77 integration cases and 15 lifetime and heap
cases. The collector's 64-write heap check retained zero bytes, and its two
functional cases passed with AddressSanitizer and UndefinedBehaviorSanitizer.
The native service build and cache check passed, along with three broker
lifecycle and five broker heap cases. The standard post-commit hook
published a static AArch64 Activity executable to the guest-sync store.

The complete guest workspaces, host test logs, source patch and kernel
digests are under `~/.local/state/vinix/section18-activity-closed-history`.
The checked `closed-history-proof.tar.gz` matched the original workspace
and has SHA-256 `e671f80e9b65323ca340e3c346385a2a3736dafc819849c61252536d63405969`.
The adjacent publication log and executable identity record the app build.

### Initial history support qualification

The headless desktop stage passed all 74 Activity cases and three lifetime
cases with source base `d57ed7705` and this change applied. The checkpoint
test retained zero bytes over 24 writes and reads. The Startup Apps memory
test retained 375,200 bytes. Three preference lifetime cases also retained
one compiler-allocated `ActivityApp` per fixture before and after this change.
Each retained app grew from 115,240 to 115,280 bytes with the inline archive
state. The logs are under `~/.local/state/vinix/activity-resource-history-v1`.

## Process history qualification

Isolated aarch64 and x86-64 builds from `0ecab55c7` with this Activity Monitor
change passed the process-table fixture in QEMU. The host ran 70 Activity
Monitor tests and three lifetime tests successfully. The full host runner
reported a Startup Apps allocation failure. The same test retained
375,200 bytes on the unmodified revision and with this change.

The retained kernels, guests and logs are in
`/Users/alex/code/vinix-artifacts/section18-activity-20261201`. The SHA-256 of
the checked `SHA256SUMS` manifest is
`9e35fc5572f246790592146ee7a688aaeb647bb9f1755ca92ac4b2eae30b892d`.

`metrics.c` checks advancing machine and per-core CPU counters, regular-file and
positioned logical I/O accounting, and INET UDP loopback payload counters.
`/proc/stat` uses USER_HZ=100. `/proc/activity_io` reports completed physical disk
bytes and INET payload bytes, including loopback and excluding Unix sockets and
protocol overhead. `/proc/<pid>/io` uses rchar/wchar for logical regular-file
bytes, read_bytes/write_bytes for physical I/O attributed to the submitting
thread, and net_recv_bytes/net_send_bytes for payload. Background writeback is
not assigned to the original writer. Physical completion accounting covers
AHCI, NVMe, ATA, VirtIO and Apple ANS storage.

The allocation allowlist records two Apple SMC device objects and two Resource
registrations: the existing battery and the new battery-power device. They are
created once and retained by their global pointers and devtmpfs for the kernel's
lifetime; repeated reads do not create devices. The installed V compiler also
reports allocation categories missing from the repository's older allowlist and
its x86 warning-only source scan has pre-existing import/interface errors. A
baseline comparison must distinguish those from new allocation sites rather
than accepting all warnings. The complete ARM scan introduces only the owned
battery-power object and registration; the new polling Text builders remain on
the stack. The guest regression measures every monitored procfs path directly.
