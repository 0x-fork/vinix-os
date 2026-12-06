# NTsync userspace conformance

The V fixture exercises the Linux `/dev/ntsync` ioctl ABI through ordinary
file descriptors. It does not import the Vinix driver or model its internals.
The request numbers and layouts follow Linux `include/uapi/linux/ntsync.h`;
the behavioral reference is Linux `drivers/misc/ntsync.c` and
`tools/testing/selftests/drivers/ntsync/ntsync.c`.

The probe checks semaphore limits and consumption; recursive and abandoned
mutexes; manual/auto events and pulse; atomic wait-all and ordered wait-any;
alerts, including current Linux's non-event alert behavior; monotonic and
realtime absolute deadlines; input validation, domains, descriptor aliases,
64-object waits and user-copy faults. Read-only output tests check the Linux
rule that a successful state change is retained when its final copyout fails.

Concurrent checks cover pulse with blocked waiters, wait-all without partial
consumption, alert wakeups, interruptible infinite waits, 100 arrival/wakeup
schedules, descriptor closure and reuse during waits, and four threads making
10,000 increments each under an NT mutex. The finite deadlines bound failures.
The pulse test waits for each thread to enter its call, then allows scheduling
time before pulsing; it verifies actual completion and the final event state.

Creation, acquisition, timeout, abandonment and closure are repeated in the
churn test. Vinix runs additionally compare every `/proc/slabinfo` size class
and large allocation count before and after 200 identical cycles, following
32 warmup cycles and the filesystem's reclamation grace period. These are
exact counter comparisons; a growth is a failure. The Linux reference omits
only the Vinix-specific slab format check.

## Build and run

Build a matching kernel separately and use a fresh external state directory:

```sh
build-support/run-v-tool.sh tests/ntsync/run.v --arch x86_64 \
  --kernel-dir /path/to/x86/kernel --state-dir /path/to/state/ntsync-x86

VINIX_AARCH64_SYSROOT=/path/to/musl/sysroot \
build-support/run-v-tool.sh tests/ntsync/run.v --arch aarch64 \
  --kernel-dir /path/to/arm/kernel --state-dir /path/to/state/ntsync-arm
```

`CC_AMD64` selects the x86 musl compiler; `CC` and
`VINIX_AARCH64_SYSROOT` select the ARM compiler and sysroot. `--timeout`
defaults to 600 seconds. The runner keeps private copies of the kernel and
probe, builds its initramfs and ISO, and records their SHA-256 hashes together
with the actual QEMU command in `inputs.json`. `serial.log` retains the guest
output; `result.json` records the supervising runner's status, verdict and log
hash. A source build also hashes every fixture source and its generated C.

To boot an already validated probe without recompiling it, pass
`--prebuilt-init /absolute/path/to/build/init`. Its ELF64 architecture is checked
before it is copied into the fresh state directory. This option also works with
`--reference` and `--build-only`. The manifest identifies supplied probes as
prebuilt and records their exact hash; it does not claim they were built from
the current fixture sources.

Run the same fixture on a Linux host with a working NTsync device:

```sh
build-support/run-v-tool.sh tests/ntsync/run.v --arch x86_64 --reference \
  --device /dev/ntsync --state-dir /path/to/state/ntsync-linux
```

The Linux device must already exist and be accessible. Its absence is a
failure, not a skipped or passing conformance test. `--build-only` retains a
static native probe without booting or running it. The resulting `build/init`
accepts `--reference [--device PATH]` to run and exit on Linux, or
`--guest-reference` to omit the Vinix slab check and wait after a successful
Linux guest run. With no arguments it runs all Vinix checks and waits after
printing `NTSYNC CONFORMANCE: PASS` for the supervising VM runner.

The [Linux reference VM runner](reference/README.md) can instead boot a
separately supplied Linux kernel and matching NTsync module with this exact
probe ELF. It retains the serial log and hashes of all supplied inputs.

Passing this fixture establishes the exercised native ELF64 ABI behavior. It
does not demonstrate Wine/Proton integration, translated/ELF32 ioctls, physical
hardware, or every possible scheduler, memory-mapping and descriptor race.
