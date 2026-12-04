# Kernel resource exhaustion

Build both kernels in isolated worktrees, linking this checkout's untracked
kernel dependencies as described in AGENTS.md. Run the accounting and lazy-root
rollback host tests:

```sh
V=/path/to/v tests/kernel-resources/run-host.sh
```

The entry point invokes the maintained V controller; fixture staging, compiler
selection, temporary-directory cleanup and test execution live in `run-host.v`.
`TMPDIR` selects the scratch filesystem.

The host suite exercises concurrent reserve/grow/shrink/release, owner limits,
global limits, fixed account exhaustion, stale generations, surviving creator
accounts and denied lazy-root allocation followed by retry and disposal.
It also distinguishes invalid/stale requests, account/object exhaustion,
global/owner byte ceilings and cgroup refusals. Rejected reservations preserve
all live charges, while their reason and pre-rollback usage remain recorded.

`/proc/kernel-resources` retains `Denied` plus six `Denied.<reason>` counters
and the latest rejected owner identity, resource kind, byte request and global/
owner usage. These describe the kernel-budget admission gate; physical-memory
failures and unrelated syscall errors are outside these counters. Existing
limits and admission order are unchanged.

The V `budget` case in `tests/linux-compat/run` preopens the diagnostic file,
exhausts an ordinary user's mapping allowance, checks its exact ENOMEM and
owner-limit evidence with fixed buffers after releasing one mapping to allow
the kernel's read scratch reservation, then unmaps everything and verifies
allocation recovers. Its isolated guest runs on both native architectures.

### Files that outlive their creators

Installing Minecraft on the physical M1 stopped with `EAGAIN` while the
installer was spawning curl for the assets. SSH could still connect but could
no longer start a shell. Each retained file kept its creator's accounting
record, and those records shared the 4,096 slots needed by live processes.
Closed creators now retain their byte and cgroup charges in a table bounded by
the existing object ceilings. The 4,096-account limit applies to open accounts.

The regression leaves one tmpfs file from each of 4,608 reaped processes and
then unlinks them. The original ARM64 kernel at `ff66b218e` refused fork at
4,095 files and reported 4,096 accounts and one `Denied.accounts` event.
The fixed ARM64 and x86-64 guests reached 4,609 accounts without an admission
denial and returned to within one account of their starting counts after unlink
and deferred cleanup.

```sh
tests/kernel-gaps/run-native --arch aarch64 --kernel-dir /path/to/arm/kernel \
  --source tests/kernel-resources/filecreatorfixture/core.v --no-network \
  --state-dir /tmp/file-creators-arm --timeout 900 \
  --expect 'FILE CREATORS: PASS' --fail 'FILE CREATORS: FAIL'
```

Run the same fixture with `--arch x86_64` and a fresh state directory. The
kernel builds and transcripts are retained outside Git in
`~/.local/state/vinix/m1-minecraft-budget.teZUnq/`.

### Native resource exhaustion

Boot the native-page guest on each architecture:

```sh
tests/kernel-resources/run --arch aarch64 --kernel-dir /path/to/arm/kernel --state-dir /tmp/resources-arm
tests/kernel-resources/run --arch x86_64 --kernel-dir /path/to/x86/kernel --state-dir /tmp/resources-x86
```

Each state directory must be new. Images contain only disposable fixture files;
networking is disabled. The guest exhausts descriptors, mappings, files, sockets,
empty packet records, SysV semaphore/shared-memory registries, tmpfs attributes,
inotify instances, threads and processes. It checks message-queue removal,
epoll add/delete reuse, protection-split failure, shared-memory removal while
attached, failed ELF load cleanup, and that another workload can run afterwards.
It checks EOF-terminated scripts, bounded interpreter recursion, FIFO unlink
during blocking opens, dynamic PTY aliases, and PTY opens racing master close.
Overlay quota failures preserve source names and existing whiteouts, including
a late ACL failure; after releasing quota, creation and rename succeed.
A lazy shared mapping first faults after its creator has exited; a queued file
passed through SCM_RIGHTS is received and read after its creator has exited.

Accounting checks wait for the grace period and periodic reap. Released file,
descriptor, socket, IPC, mapping, process and scratch reservations must return;
the existing per-CPU dead-stack slots are allowed bounded retention.

Also run the existing private-page/pager/mapped-writeback host suites with
ASan/UBSan; the paging, resource-open and mapped-writeback QEMU regressions;
`tests/desktop-perf/run --scenarios=ops,churn,cache`; both architecture builds;
`tests/kernel-allocs/run.sh`; and desktop `idle,apps,drag` scenarios. Existing
allocation allowance failures and unrelated retention must be compared with
baseline rather than silently accepted into the allowance file.
