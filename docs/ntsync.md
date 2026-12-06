# NTsync

Vinix provides the Linux NTsync ioctl interface at `/dev/ntsync` on x86-64
and ARM64. Each device open creates an independent synchronization domain.
The device is available to ordinary users; object descriptors are created
with close-on-exec and retain their domain even after its original descriptor
has been closed.

This is a native V kernel implementation. It uses Vinix resources, descriptor
reservations, kernel allocation budgets, user-copy helpers, timers and
interruptible event waits. It does not require the optional LinuxKPI driver
configuration.

## Interface and behavior

The interface implements all 14 requests in the referenced Linux UAPI:

| Objects | Operations |
| --- | --- |
| Semaphores | Create, release, read count and maximum |
| Mutexes | Create, recursive acquire, unlock, mark owner dead, read state |
| Events | Create manual/auto reset, set, reset, pulse, read state |
| Domain waits | Wait-any, atomic wait-all, optional alert object |

Wait arguments use the Linux 40-byte layout, explicit 32-bit descriptor
entries and owner IDs, and 64-bit user addresses and absolute deadlines.
There may be up to 64 ordinary wait objects plus an alert. Deadlines use
monotonic time unless `NTSYNC_WAIT_REALTIME` is set; `UINT64_MAX` means an
infinite wait. Mutex owner IDs are opaque caller-supplied values, not Vinix
thread identifiers. Userspace is responsible for reporting an owner's death
with `NTSYNC_IOC_MUTEX_KILL`.

Successful waits consume semaphore counts and auto-reset events, or acquire
mutex ownership. Wait-all consumes every ordinary object together. A wait
that acquires an abandoned mutex returns `EOWNERDEAD` after performing the
acquisition and publishing its index. Wait-any examines initially available
ordinary objects in array order before its alert. Wait-all rejects duplicate
objects, including descriptor aliases and an alert alias; wait-any permits
duplicates. Zero-object wait-all succeeds, while zero-object wait-any can
wait for an alert, interruption or timeout.

An event pulse selects and acquires eligible queued waits before clearing
the event's temporary signaled state. It does not depend on an awakened
thread running before that reset. Queued wait-all requests are examined
before wait-any requests on an object transition. An already committed
acquisition takes precedence over a simultaneous interruption or timeout.

Object mutations are not rolled back if their final user-copy operation
fails. For example, an event set with an unwritable result address still
changes the event, then returns `EFAULT`. Other invalid pointers, wrong
object types, unrelated domains, invalid flags, nonzero padding and invalid
owners are rejected with the corresponding Linux errors.

## Locking and lifetime

One lock per domain protects object state and intrusive wait queues. This
makes multi-object acquisition atomic without acquiring several object
locks. Wait frames retain every referenced object and remove all their
queue entries under that same lock before releasing references. Closing or
reusing a descriptor therefore cannot free an object that an in-flight
wait still uses. Objects independently retain the parent domain.

Runtime resource and wait-frame allocations are fallible and charged to
the caller's kernel budget. Every construction, publication, error and
completion path returns its allocations and charges. Timers are disarmed
before their stack storage goes away. The device and its resource interface
box are the two intentional allocations that live for the whole boot.

The single domain lock is a deliberate initial design choice. Linux uses
finer object locking in several paths. Correct behavior here does not imply
identical contention scaling or Wine/Proton performance.

## Provenance

The ABI, state transitions and observable behavior were adapted from these
upstream Linux files at commit
[`9d6d8bdd5ad5f97fc1894cdf89a6aeb3184d49d3`](https://github.com/torvalds/linux/tree/9d6d8bdd5ad5f97fc1894cdf89a6aeb3184d49d3):

- [`include/uapi/linux/ntsync.h`](https://github.com/torvalds/linux/blob/9d6d8bdd5ad5f97fc1894cdf89a6aeb3184d49d3/include/uapi/linux/ntsync.h)
- [`drivers/misc/ntsync.c`](https://github.com/torvalds/linux/blob/9d6d8bdd5ad5f97fc1894cdf89a6aeb3184d49d3/drivers/misc/ntsync.c)
- [`Documentation/userspace-api/ntsync.rst`](https://github.com/torvalds/linux/blob/9d6d8bdd5ad5f97fc1894cdf89a6aeb3184d49d3/Documentation/userspace-api/ntsync.rst)
- [`tools/testing/selftests/drivers/ntsync/ntsync.c`](https://github.com/torvalds/linux/blob/9d6d8bdd5ad5f97fc1894cdf89a6aeb3184d49d3/tools/testing/selftests/drivers/ntsync/ntsync.c)

The original driver is Copyright (C) 2024 Elizabeth Figura
`<zfigura@codeweavers.com>`, licensed GPL-2.0-only. The adapted kernel module
retains that license and attribution. Linux code is not built or linked into
this module; resource integration and queue storage use Vinix's native APIs.

## Validation

The maintained [userspace conformance fixture](../tests/ntsync/README.md)
checks the ioctl ABI through ordinary file descriptors, including concurrent
waiters, faults, descriptor reuse and allocation retention. A separate
[Linux reference runner](../tests/ntsync/reference/README.md) boots a supplied
Linux kernel and executes the exact same static x86-64 probe ELF. Test
sources and runners belong in Git; generated C, kernels, images and logs
belong in an external evidence directory.

The implementation was developed from Vinix
`2e57cb907548cdb1ecbaddd3edcdf0085a883ed4`. Production kernels were built
with V `9234793fd35618118b5455ab6dcb8c1e1c085bb4`, Clang/LLD 19,
`LIMINE_MP=1` and `SERIAL_LOG=1`. The x86-64 QEMU run passed 10,754 checks
with zero failures. Its four-thread mutex test reached exactly 40,000
increments. Following 32 warmup cycles and a reclamation grace interval,
200 further lifecycle cycles left all 14 slab size-class counts unchanged
and large allocations at 220 pages before and after.

The ARM64 QEMU run passed 10,758 checks with zero failures, also reaching
40,000 protected increments. Its equivalent 200-cycle retention window
left all 18 slab size-class counts unchanged and large allocations at
81 pages before and after. Both final VM runs used the maintained runner
and exited with a passing supervising status.

The exact same x86-64 probe passed 4,704 checks with zero failures against
Debian Linux 7.3.7 and its matching NTsync module. That reference run omits
only the Vinix-specific slab-counter checks. The probe SHA-256 is
`8787998212100b0c0f444f3a819990e7ae6803e54854782886c52a04d8428214`.

The generated C was also reviewed for both architectures. The existing
allocation checker compiled both architectures successfully for the baseline
and the implementation. Its overall gate reports pre-existing allowance
gaps on the baseline. Comparing reports adds exactly the device and box
allocations in `initialise()`; those two sites have explicit allowances.
No unrelated allowance was added to hide the baseline findings. The runtime
repetition test checks explicit allocations that the compiler report alone
cannot establish as reclaimed.

The complete qualification bundle is retained outside Git at
`/workspace/scratch/d04756e3393c/ntsync-qualification-2026-12-06/`.
It contains the kernel source delta, test-source revision and hashes, both
generated kernel translations, built kernels and probes, complete final
guest directories, Linux reference inputs, firmware and build/audit logs.
The V typed-inventory checker recorded and verified all 107 regular files
and 47 directories, including permissions, sizes and content hashes.

- Archive: `/workspace/scratch/d04756e3393c/ntsync-qualification-2026-12-06.tar.gz`
- Archive SHA-256: `50cb5e8002fe6c39241d725d02c25f06e2f29466b165f9d62dcc69b9a3cbb277`
- Inventory: `/workspace/scratch/d04756e3393c/ntsync-qualification-2026-12-06.inventory.json`
- Inventory SHA-256: `2c681402e73ed4d953f9421e8422e0a2ab570c65bc5e71939e82831ab3e2e863`

Native conformance does not establish Wine/Proton integration, translated
ELF32 or ELF64 ioctl forwarding, physical hardware behavior or game
performance. Those require separate end-to-end validation.
