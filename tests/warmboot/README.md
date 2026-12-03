# ARM64 warm kernel reload

The runtime test starts on a four-CPU QEMU machine with VirtIO block storage
and Ethernet. PID 1 checks the privilege gate, malformed ELF rejection and
unloading before it runs the administrator command with a replacement ELF on
the root filesystem. It runs on each logical CPU and submits the reload from
CPU 3. Two handoffs must produce new boot IDs, bring up all four CPUs and
preserve the round counter on the block device. QEMU runs with reset disabled.

```sh
make -C kernel ARCH=aarch64 CC=clang LIMINE_MP=1
VINIX_WARMBOOT_REPLACEMENT=/path/to/replacement.elf \
  v -path '@vlib|@vmodules|tests/hardware-platform' run tests/warmboot/run.v \
  --arch aarch64 --kernel kernel/bin/vinix --scenario reload
```

Build the replacement with the same `LIMINE_MP` setting. Use
`VINIX_HWTEST_TCG=1` to select TCG and `--state-dir` to retain the test evidence.
See the [administrator instructions](../../docs/kernel-reload.md) for M1
support and how to run the command over SSH.

## Qualification

The ELF loader tests and both QEMU scenarios passed with the kernel changes
applied to `5bfe76a899a6cbf9f2f19c299d00c9d6eaff6941`. The runtime test used
separately linked ELFs under QEMU 11.1.3. The serial log records one firmware
startup, two handoffs and three starts of PID 1. The guest ran on every CPU
after each handoff, checked the real-time clock and boot IDs, and left the
expected counter on the VirtIO disk. Physical M1 device shutdown remains
unverified.

The retained bundle is `/Volumes/V18RebuildProof/warm-reload`. Its
`SHA256SUMS` digest is
`52a15a017fb7724411ade20aa3229adf79c5a86ab02e7c55487b5f855b29cadf`.

## Early entry test

The opt-in entry test loads a second copy of the ARM64 Vinix ELF into a
separate physical range. It builds the replacement memory map and page tables,
passes through the retained Limine responses, and branches from the running
kernel to the replacement entry point. The test needs to reach PID 1 using the
replacement's own page tables. QEMU runs with reset disabled.

Run the V loader tests and build the entry-test kernel in a separate checkout.

```sh
v -gc none test kernel/warmboot/image
make -C kernel ARCH=aarch64 CC=clang LIMINE_MP=0 VFLAGS='-d warmboot_selftest'
v -path '@vlib|@vmodules|tests/hardware-platform' run tests/warmboot/run.v \
  --arch aarch64 --kernel kernel/bin/vinix --scenario entry
```

Set `VINIX_AARCH64_SYSROOT` if the musl sysroot is outside the default
repository location. To exercise the ELF parser and staging against the
linked kernel, set `VINIX_WARMBOOT_TEST_KERNEL` to its absolute path when
running the V tests.

The entry test runs before device initialization on a one-CPU QEMU machine.

The original entry test passed on ARM64 QEMU with the changes tested against
`c316ea6ef`. The resident kernel ran at physical address `0x77120000` and the
second instance ran at `0x40940000`. The serial log records one firmware
startup and the second kernel starting PID 1. The standard ARM64 build also
passed the ICMP live patch test. The builds, loader tests, QEMU logs and
checksums are under `/Volumes/V17KernelX86/warmboot.iPtkw6/`.

## Display DMA retirement test

The `display-dma` scenario uses memory-backed T8020 DART registers and page
tables in a QEMU guest. It verifies that the reload code preserves inherited
scanout mappings, removes the old kernel's leaves and shared tables, restores
private roots and stream enable bits, and refuses an invalidation while the
DART is busy. Physical DCP firmware and display hardware require an M1 test.

Build the fixture in a separate checkout so the test flag takes effect.

```sh
make -C kernel ARCH=aarch64 CC=clang LIMINE_MP=1 VFLAGS='-d dcp_handoff_selftest'
v -path '@vlib|@vmodules|tests/hardware-platform' run tests/warmboot/run.v \
  --arch aarch64 --kernel kernel/bin/vinix --scenario display-dma
```

The ELF loader and display codec tests passed along with `display-dma`,
`entry`, and `reload` under QEMU 11.1.3. The tested kernel changes were
applied to `89c24180be0f435c2f554c59f54f4119ce8952de`. The retained bundle
is `/Volumes/V17KernelX86/dcp-handoff-proof`. Its `SHA256SUMS` digest is
`82216992e9349d30ec0917da5a5a4855cd7d8cd1281bfd1550b233cf5dd6db91`.

## Physical M1 staging test

On 2026-12-03, the M1 booted the EFI deployment of
`f6eb8a2ced5889457f3e3bf03d2be515123dfb75` with four CPUs online. The external
GOP handoff suppressed native DCP. A separately linked production ELF passed
the host loader tests with and without debug sections. Both copies matched
their checksums after transfer over SSH to the M1.

Both `--load` calls returned `ENOMEM`. A sparse 4 MiB invalid file reached
ELF validation and returned `ENOEXEC`. An 8 MiB invalid file returned `ENOMEM`
and increased the physical allocator's failure counter by two while
`/proc/vmpressure` reported about 5.55 GiB free. This isolates the first
failure to the contiguous file buffer allocated before ELF validation. The
loader returned before allocating the replacement arena or stopping devices.
SSH remained available and the boot ID and online CPUs stayed the same.

The retained bundle is `/Users/alex/.local/state/vinix/m1-warm-reload.upOUwy`.
Its `SHA256SUMS` digest is
`1691082131faed31141ddbabfcdbe00889dd500936c6d325065056c4300f7823`.

## Staging memory regression

Build the resident and replacement with `LIMINE_MP=1` and
`VFLAGS='-d warmboot_selftest'` in a separate checkout. Run `reload` with
`VINIX_WARMBOOT_REQUIRE_RESERVES=1`. The test build disables runtime arena
allocation after boot so staging has to use the reserved regions. The guest
loads the same image three times before unloading, then performs the two
four-CPU handoffs.

The ELF loader tests and all three ARM64 scenarios passed on QEMU 11.1.3
with the changes applied to `0bb3970b7abd49f4a385eb1ffce2e26c82bf74b7`.
The bundle is `/Users/alex/.local/state/vinix/m1-warm-staging-fix`. Its
`QUALIFICATION_SHA256SUMS` digest is
`b4afaff689f949b94bf8f44cbb50673ff8dadc9dfcbaaec1706e5b1cf98489bf`.
