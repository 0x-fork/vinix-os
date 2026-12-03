# Resource groups

Vinix's `cgroup2` filesystem enforces hierarchical memory, CPU, disk I/O and
task limits on AArch64 and x86_64. A process inherits membership at creation;
writing its PID, or `0` for the caller, to `cgroup.procs` moves its whole workload.
Membership, task reservations and creator-owned kernel reservations move together.
Failed admission returns `EAGAIN` and preserves the old membership and charges.
A move within a full common parent needs no temporary extra quota.

`cgroup.vinix.processes` reports two live process counts from a single scan of
the kernel process table. `direct` counts processes in the open file's group
and `subtree` includes that group and all descendants. The counts include
published userspace processes visible in the reader's PID namespace, excluding
exiting processes. Each process counts once even if it has multiple threads.
`pids.current` reports tasks for quota accounting. An inherited descriptor for
a group outside the reader's cgroup namespace returns `EACCES` on read. Use one
read of at least 64 bytes at offset zero to sample both fields together. Each
read takes a fresh sample and uses the cgroup file's normal access permissions.

`/proc/PID/cgroup_identity` identifies the count file for a visible live
process. Its first line contains the process accounting ID and the count file's
device and inode as three decimal numbers. Its second line is the unified
cgroup path relative to the reader's cgroup namespace. It is empty when the
process or group is outside the reader's namespaces. A consumer can compare
the device and inode with `fstat` on the count descriptor it opened through a
visible cgroup2 mount. The count descriptor uses normal filesystem permissions.

**Descendant groups** in Activity Monitor reads `nr_descendants` from the
verified `cgroup.stat`. It includes every live cgroup below the displayed
group, including empty groups at any depth. Creating or removing a group
updates the count. A verified zero displays as `0`, and an unavailable
count displays as a dash.

**Descendant limit** and **Depth limit** display the group's configured
`cgroup.max.descendants` and `cgroup.max.depth`. A configured zero prevents
creation below that group. **Unlimited** means there is no configured limit
for that control at the displayed group. Ancestor settings and the absolute
depth limit still apply. An unavailable value displays as a dash.

Activity Monitor reads `cgroup.freeze` for **Local freeze**. The local
setting can be off while **Effective freeze** is on because an ancestor
froze the group. The latter reads `frozen` from the verified `cgroup.events`
file. **Population** reads `populated` from the same snapshot. A group is
**Populated** when it or a descendant contains a live process. The view
shows **Empty** when the kernel reports zero for that state and a dash
when the snapshot cannot verify it. Activity Monitor reads the file once
per refresh when either field is visible.

**Available controllers** reads `cgroup.controllers` for the displayed
group. **Enabled for child groups** reads `cgroup.subtree_control`. Those
enabled controllers become available to each direct child. Activity Monitor
shows **Empty** for a verified empty list and a dash for an unavailable
list. Each read uses the verified group directory and happens while its row
is visible.

**Configured CPUs** and **Configured memory nodes** show the group's local
selections from `cpuset.cpus` and `cpuset.mems`. A verified unset selection
shows **Inherited**. **Effective CPUs** and **Effective memory nodes** show
the resulting selections from `cpuset.cpus.effective` and
`cpuset.mems.effective`, with **Empty** for a verified empty effective list.
Each field refreshes while visible and shows a dash when unavailable.
`0` identifies CPU or memory node zero. Vinix exposes these sets for
compatibility reporting. Actual scheduler and memory placement can differ.

| Control | Enforcement and accounting |
| --- | --- |
| `pids.max` | Atomic admission counts threads, including concurrent clones and `CLONE_INTO_CGROUP`, through every ancestor. Exec transfers its task reservation, so it succeeds at the ceiling. Exit releases the task reservation. |
| `memory.max` | Committed anonymous memory plus the kernel reservations described in [kernel resources](kernel-resources.md). Kernel admission fails with `ENOMEM`; anonymous excess selects the largest process, or the whole group with `memory.oom.group=1`, for `SIGKILL`. Lowering the limit checks existing usage immediately. |
| `memory.high` | Anonymous commitment above the threshold records a high event and adds a 10 ms delay at the next safe userspace boundary. It does not kill the workload. |
| `memory.swap.max` | Limits logical nonresident anonymous backing, including compressed pages and encrypted disk swap. Each backing is charged once to its origin and ancestors, even after fork. The last mapping reference releases quota independently of temporary fault or worker pins. `0` prevents new pageout backing; already paged data remains valid. |
| `cpu.max` | Scheduler quota and period, in microseconds, apply through every ancestor. Exhausted groups wait until the next period. `cpu.stat` reports actual user/system CPU time, periods and throttling. Killing or exiting a throttled task remains possible. |
| `io.max` | Per physical device `major:minor`, `rbps`, `wbps`, `riops` and `wiops` share virtual service clocks across parallel issuers and ancestors. `max` removes a particular rate. `io.stat` reports actual device bytes and completed transfers. |

`pids.peak` reports the highest subtree task count over a group's lifetime.
`pids.events` reports `max N`, the cumulative denials charged to this
group's quota. If a descendant triggers an ancestor's limit, the ancestor
receives the event. Activity Monitor shows both counters through its
verified Groups view.

`cpu.stat` records `throttled_usec` for the group that exhausts its CPU quota.
When that group first enters throttling in a period, the kernel adds the
remaining scheduled time in that period. Activity Monitor shows the
cumulative counter as **Scheduled CPU throttle time** in Groups.
**CPU periods elapsed** reads the cumulative `nr_periods` count from the
same verified `cpu.stat` snapshot. The kernel accounts for elapsed
periods when charging CPU work, including with an unlimited quota. The
count survives member exit and changes to the quota or period length.
The same view shows the group's configured **CPU quota** and **CPU period**
in microseconds from its verified `cpu.max`. `max` displays as **Unlimited**
with its configured period, while unavailable fields display a dash.
Ancestor quotas continue to constrain a group with an unlimited local quota.

**Group CPU %** shows the CPU time used by the group and its descendants
between two verified `cpu.stat` samples, divided by the elapsed monotonic
time. One fully occupied CPU is 100%, and several busy CPUs can exceed
100%. Work done by a descendant that exits within the interval still
counts. An unchanged counter displays zero. The first observation, a
new group identity, an unavailable sample or a counter reset displays a
dash until there is another valid interval.

**Disk read rate** and **Disk write rate** show bytes per second for the
group and its descendants. **Disk read ops/s** and **Disk write ops/s** show
completed device requests per second. Activity Monitor divides each counter
change between two verified `io.stat` observations by their shared elapsed
monotonic time. The first observation, an unavailable snapshot, a different
group identity or a counter rollback displays a dash. Two valid observations
with the same counters show zero. Reopening Groups or resuming sampling
starts a new interval.

**Top disk for reads** and **Top disk for writes** identify the devices
that contributed the most cumulative bytes in each direction. They show
the device's `major:minor` and byte count from the same verified `io.stat`
read. A direction with no accounted bytes shows zero without a device.

`io.max` lists the group's configured device rates. Activity Monitor's
**Devices with local I/O limits** counts distinct device IDs with at least
one finite read or write rate in bytes or operations per second. The same
verified snapshot provides **Local I/O limit types**, which shows the types of
rate configured for the group. A verified control with no finite rates shows
zero devices and **None**. Unavailable controls appear as dashes. Ancestor
disk limits can apply even when the local count is zero.

`memory.events` counts OOM enforcement decisions in `oom` and the processes
selected for `SIGKILL` in `oom_kill`. Each event is charged to the group whose
`memory.max` triggered enforcement. With `memory.oom.group=1`, one event can
select several processes. The counts remain readable after those processes
exit or an administrator clears the limit. Activity Monitor's Groups view
shows both verified counters, with a dash for each unavailable value.

`memory.oom.group` configures the group's policy for anonymous OOM
enforcement. With `0` the kernel selects the process with the most anonymous
memory in the group and its descendants. With `1` it selects every eligible
process in that subtree. An ancestor's limit uses the ancestor's policy.
Activity Monitor reports the current setting as **Largest process** or
**Whole group**. Counters retain earlier events when the policy changes.

**Swap usage** in Groups shows logical nonresident anonymous bytes charged to
the group and its descendants through `memory.swap.current`. **Swap limit**
shows its configured `memory.swap.max`. Ancestors can impose tighter limits.
Zero usage and limits display as zero bytes, and `max` displays as
**Unlimited**. Missing or unverified values display a dash. The view skips
the global root's swap scan. A cgroup namespace root can show its own values.
**Swap limit denials** reads the cumulative `swap_max_events` field from
the verified `resource.pressure` snapshot. Each denied reservation counts
against the first group whose limit rejects it, so an ancestor can record
a descendant's denied reservation. Denials remain after members exit or
the limit changes. A verified zero displays as `0`. Missing or unverified
counters display a dash.

`memory.current` is logical committed anonymous usage plus conservative kernel
capacity reservations, rather than RSS. `memory.stat` separates `anon`, `kernel`
and `anon_paged`; `memory.peak` records their total peak. Pageout and `PROT_NONE`
preserve anonymous charges. Resident COW frames and shared aliases divide their
charge among owners; nonresident fork backings use mapping references rather
than transient worker references. Migration includes the committed anonymous
workload in destination admission. Counts and publication share the process
table lock with membership changes. A busy page map retains its previous count.

Activity Monitor's **Anonymous charge** and **Kernel reservations** show
the corresponding bytes for the group and its descendants from verified
`memory.stat`. Anonymous charge includes committed nonresident backing.
The existing **Swap usage** shows the separately charged nonresident bytes.
Zero displays as zero bytes, and a missing or unverified field displays a
dash. The regular refresh reads at most one visible breakdown and rotates
through multiple visible groups. Scrolling clears the prior viewport's
samples. The view skips the global cgroup root to avoid resampling every
process map on the machine. A verified cgroup namespace root can show its
own group's values.

Anonymous limits are checked every 16 newly committed pages. This permits
bounded fault-batch overshoot, plus concurrent in-flight work; it is not a
preallocation guarantee for every anonymous page. Maintenance refreshes counts
once per second, allowing recovery after unmap without reading a controller
file. Exec/exit invalidate old address-space charges. Exited thread stacks cease
to consume the workload's group quota, while their physical reservations remain
in the global creator budget until the scheduler can free them. Surviving IPC,
file and shared-mapping objects retain their creator reservations.

Disk rates pace completed I/O at syscall/fault return and after background
writeback batches. Device, filesystem and VM locks are released before waiting.
The first operation or batch can therefore burst; this is not a pre-dispatch
block queue. Cache hits consume no disk quota. Dirty cache pages retain their
original dirtier's controller and split writeback runs at changes of origin.
Changing a child's limit cannot cancel a parent's outstanding service debt.
An independent maintenance worker keeps cleanup and notifications running while
writeback is throttled. Native VirtIO, ATA, AHCI, NVMe and Apple ANS transfers
use physical device identities; native hardware paths beyond QEMU were built
but not exercised by these tests.

`resource.pressure` is a Vinix extension on each nonroot group. Open it read-only
and use `poll` or `epoll` with `POLLIN`/`POLLPRI`. An initial snapshot is ready;
subsequent configuration changes, pressure level transitions and quota events
make it ready again. Reading at offset zero acknowledges that generation and
returns a fixed snapshot with usage, limits and event counters. Independent
opens acknowledge independently; `dup` and fork share the open description.
The `memory_peak` field reports the inclusive charged-memory peak from the
same controller snapshot as `memory_current`. It retains the observed peak
after descendants exit. Reading this field through `resource.pressure`
uses the recorded controller value without walking process page maps.
Maintenance delivers notifications about once per second. There are 128
system-wide subscription slots; exhaustion returns `ENOSPC`, and closing the
last description makes its slot reusable. This interface does not implement
Linux PSI stall-time averages or trigger syntax.

Configuration writes are limited to 4096 bytes and checked for numeric overflow,
unknown I/O fields and duplicate keys. Disk accounting has 32 device records per
group. Hierarchies have an absolute depth limit of 64; `cgroup.max.depth` and
`cgroup.max.descendants` impose tighter limits. `cgroup.stat` counts live
descendants. Retirement prevents late task admission through an old directory
descriptor, and failed directory publication rolls back the live hierarchy
count. Removing a group releases its descendant slot.

The existing directory, namespace and controller objects retain mount lifetime,
including after `rmdir`; they remain charged to their creator budget. Repeated
directory creation is bounded by that budget, but does not regain metadata
quota through removal. Text replacement keeps its reservation throughout the
five-second reader grace period. Full controller-object reclamation remains
part of the kernel lifetime work. File cache ownership, memory protection
(`memory.min`/`low`), CPU/I/O weights and cpuset placement are not enforced by
this change. Legacy files for those controls retain their existing readback
behavior. A zero anonymous memory limit uses the existing one-byte sentinel.

See [acceptance tests](../tests/resource-groups/README.md).
