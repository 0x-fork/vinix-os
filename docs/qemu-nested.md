# Run Vinix in Vinix with QEMU

The AArch64 QEMU system layer runs a second Vinix kernel using TCG software
emulation. Hardware virtualization is not required inside Vinix.

The `vinix-qemu` launcher explicitly selects `-accel tcg`. Vinix does not
implement Linux's `/dev/kvm` API, so an outer VM accelerated by KVM does not
give this inner QEMU instance KVM acceleration. See
[Virtualization and KVM support](virtualization.md) for the supported modes.

On the build host, stage QEMU and build a desktop image containing it:

```sh
./scripts/build-qemu-system-aarch64.sh
./scripts/build-desktop-aarch64.sh --compact-initramfs --with-qemu-system
./scripts/run-desktop-aarch64.sh --no-build
```

The builder uses Alpine 3.21's native AArch64 QEMU package and copies the
AArch64 UEFI firmware from the host QEMU installation. Set
`VINIX_QEMU_FIRMWARE_CODE` and `VINIX_QEMU_FIRMWARE_VARS` if the firmware is
installed elsewhere. When overriding either path, set
`VINIX_QEMU_FIRMWARE_LICENSE` to include the corresponding notice.
Add `_SHA256` to any of these three environment variable names to check
its exact bytes during staging. [Firmware provenance](alpine-userland-provenance.md#nested-qemu-system-emulator)

Build a bootable raw image for the inner VM from the current kernel and base
userland initramfs:

```sh
./scripts/build-vinix-guest-disk.sh
```

The image is written to `build-aarch64-qemu-system/vinix-guest.img`. The
builder refuses to overwrite an existing image; move or remove it when you
intend to rebuild. You can pass an output path and a different uncompressed
initramfs tar as the first two arguments.

Copy that image into Vinix. For a Vinix desktop running in the host QEMU, a
simple way is to serve it from the host:

```sh
python3 -m http.server 8765 --bind 127.0.0.1 --directory build-aarch64-qemu-system
```

Then, in the Vinix terminal:

```sh
curl -fLo /root/vinix-guest.img http://10.0.2.2:8765/vinix-guest.img
vinix-qemu /root/vinix-guest.img
```

`vinix-qemu` creates a writable UEFI variables file under
`$HOME/.vinix-qemu`, enables the memory permissions QEMU's TCG needs, and
boots the raw image with a serial console. Set `VINIX_QEMU_GUEST_MEM` (MiB)
or `VINIX_QEMU_GUEST_SMP` to change the inner VM's memory or CPU count. The
default is 2048 MiB and one CPU. The inner image is writable and keeps its
changes across runs. QEMU leaves the inner VM's network disabled by default;
pass explicit QEMU network options after the image path if it is needed.

To open a second Vinix desktop in a window, build the small inner desktop disk,
copy it to `/root/vinix-inner-desktop.img` in the outer desktop, and open
**Vinix in QEMU** from the Start menu. The launcher shows QEMU's VNC display in
a fixed 1024×768 Vinix window and gives the inner VM 1024 MiB by default. The
viewer accepts inner resolutions up to 1024×768. On the build host:

```sh
./scripts/build-nested-desktop-aarch64.sh
python3 -m http.server 8765 --bind 127.0.0.1 --directory build-aarch64-qemu-system
```

Then, in the outer Vinix Terminal:

```sh
curl -fLo /root/vinix-inner-desktop.img http://10.0.2.2:8765/vinix-inner-desktop.img
```

The small image includes the native desktop and core applications. Create its
user profile in the inner desktop when it first starts.

The builder verifies the cached Alpine minirootfs and includes its package and
license receipt in the inner initramfs. You can pass a different output path as
the first argument or point `VINIX_ALPINE_MINIROOTFS` at another copy of the
cache. An alternate Alpine release needs its named AArch64 archive and an
`ALPINE_SHA256` pin. [Nested desktop provenance](alpine-userland-provenance.md#nested-desktop-disk)

For another image path, set `VINIX_QEMU_DESKTOP_IMAGE` before launching
`vinix-qemu-desktop` from a hosted X11 session. The plain `vinix-qemu` command
remains suitable for serial and automated boot checks. The desktop launcher
uses `VINIX_QEMU_DISPLAY=vnc=127.0.0.1:1` and writes the serial log to
`/tmp/vinix-qemu-desktop-serial.log`.

### Two-level boot check

Run `./tests/qemu-nested/run.sh` on the build host after staging the QEMU
system layer and building the AArch64 Limine loader. The check uses host
QEMU, Clang, LLD, mtools, and rsync. It boots both VM levels with one kernel
snapshot and puts plain USTAR initramfs archives on disposable UEFI FAT disks.
This also supports kernels built before compressed initramfs support.

The run requires the outer init's `VINIX NESTED QEMU: START`, the inner PID 1's
`VINIX NESTED QEMU: PASS`, and a guest-initiated shutdown reported by the host
QEMU. Set `VINIX_QEMU_NESTED_NO_BUILD=1` to use an existing kernel. The
runner takes `bin/vinix` from `VINIX_KERNEL_DIR` when set.

Set `VINIX_QEMU_NESTED_LOG` to save the shared serial trace. To keep the boot
images and QMP log as well, set `VINIX_QEMU_NESTED_STATE_DIR` to a new
directory with a short path.

For a stage with a firmware receipt, read the outer initramfs from the boot
disk and check it against the receipt from the reviewed build. The checker
verifies the receipt, both firmware files and any EDK II notice in the
module that Limine will load.

```sh
mcopy -i "$VINIX_QEMU_NESTED_STATE_DIR/outer/boot.img" \
  ::/boot/initramfs.tar "$scratch/outer-initramfs.tar"
v -cc clang -path '@vlib|@vmodules|.|build-support' run \
  tests/qemu-nested/check-firmware.v "$scratch/outer-initramfs.tar" \
  "$expected_firmware_receipt"
```

### Nested boot qualification

Revision `5cef7f143` completed the full nested boot with the retained signed
and legacy Alpine QEMU stages. Both used the original pre-gzip kernel,
unpacked 1,197 entries in the outer guest, reached the inner PID 1, and
powered off through a guest-initiated QMP shutdown. A newer kernel with gzip
support also passed, with automatic scratch cleanup. All 14 native
hardware-host test files passed.

The earlier controller used a gzip initramfs from an AArch64 release ISO.
The retained kernel expected USTAR at the first module header. Replacing
only that module in a copy of the working FAT disk with a gzip stream of the
same tar reproduced zero unpacked entries and `Could not start init process`
before the outer init's marker.

The 53-entry archive at
`~/.local/state/vinix/section18-qemu-nested.jEw2Dx/nested-boot-qualification.tar.gz`
verified against the retained evidence. Its SHA-256 is
`e3350b1d39a86aad39639705336e2a9d09d79118cd7ea75f1d235d4201891faf`.

### Firmware receipt runtime qualification

The production builder reused the signed Alpine package cache to rebuild the
stock and explicit firmware override stages with firmware staging from
`50065d9f7`. Both rebuilt receipts matched the earlier ISO qualification.
Each stage booted the inner Vinix guest under TCG inside an AArch64 HVF
guest. The stock run took 49.2 seconds and the override took 49.6 seconds.
Both reached the inner success marker and reported guest-initiated shutdown
over QMP.

The checker in `8d905ea56` verified the exact outer initramfs read back from
each boot disk. It rejected the override receipt on the stock disk, duplicate
and missing receipts, and a one-byte change to the stock EDK II notice. All
15 focused V test files passed after a retry following a host disk write
failure.

The [earlier pinned kernel and build inputs](#nested-boot-qualification)
remain available. Boot media digests, receipts, QMP and serial logs, replay
steps, and the restored verifier are in
`~/.local/state/vinix/section18-nested-firmware-boot.xIXd8R/nested-firmware-boot.tar.gz`.
The complete evidence inventory matched a fresh extraction, and the restored
checker verified the assembled modules again after their byte comparison with
the readbacks. The archive SHA-256 is
`13d9ae31c2fe26d2cf9246e31e1b631a532aa4212627c4d209fd92d5ed612c95`.
