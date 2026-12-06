# Linux reference boot

This runner boots a supplied Linux kernel in QEMU TCG and runs the **exact
static probe ELF** used by the Vinix NTsync fixture. It works when the host
kernel does not expose `/dev/ntsync` and requires no host module loading or
root access.

Build the probe with the ordinary runner, then give the resulting executable
to the reference runner:

```sh
build-support/run-v-tool.sh tests/ntsync/run.v \
  --arch x86_64 --state-dir /absolute/fresh-probe --build-only

build-support/run-v-tool.sh tests/ntsync/reference.v \
  --arch x86_64 \
  --kernel /absolute/linux-vmlinuz \
  --module /absolute/ntsync.ko \
  --probe /absolute/fresh-probe/build/init \
  --state-dir /absolute/fresh-linux-reference \
  --timeout 600
```

Use a kernel with `CONFIG_NTSYNC=y` or a kernel and **matching, uncompressed**
`ntsync.ko` built with `CONFIG_NTSYNC=m`. Omit `--module` for a built-in driver.
The kernel must also include devtmpfs, procfs, initramfs and the platform's
serial console support. No driver, kernel or binary is downloaded by this
runner. `--arch aarch64` selects the QEMU `virt` machine and PL011 console;
the supplied kernel, module and static probe must all match that architecture.
`--qemu PATH` selects an alternate QEMU executable. For an unpacked QEMU
installation, `--qemu-data DIRECTORY` supplies its ROM directory and
`--bios FILE` supplies the x86 SeaBIOS image. The reference machine uses only
its serial console and does not need a VGA ROM.

The V PID 1 mounts devtmpfs and procfs, loads the module with `finit_module`
when `/dev/ntsync` is absent, and forks `/ntsync-test --reference`. It waits
for the probe's exit status and powers off. The runner requires both
`NTSYNC CONFORMANCE: PASS` and `NTSYNC REFERENCE BOOT: PASS`; a timeout,
kernel panic, failed probe or failed module load fails the run.

The fresh state directory contains the generated init, newc initramfs,
`inputs.json` with the command and SHA-256 hashes, `serial.log`, and
`result.json`. The probe hash records that Linux tested the same executable
as the Vinix run. Pass `--build-only` to prepare the image and command without
booting. Keep generated state outside Git or in ignored `tests/**/results/`.

The fixture's `--reference` switch skips its Vinix-specific allocation counters;
the synchronization behavior checks are identical. A passing reference run
is evidence about the supplied kernel and probe, not a replacement for booting
the changed Vinix kernel and running its own fixture.
