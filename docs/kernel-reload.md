# Reload the ARM64 kernel

`vinix-kernel-reload` loads a replacement Vinix ELF from a running system
and starts it without resetting the machine. It starts a new PID 1 and
reinitializes the drivers. SSH disconnects during the handoff and can
reconnect once the new system starts the SSH service.

Both kernels need warm reload support and the same Limine MP build setting.
The replacement inherits the boot command line and initramfs modules. To
make it the default for subsequent firmware boots, install it on the boot
volume separately. The first installation of a kernel with this loader
requires a firmware boot.

From a host with SSH access, copy the AArch64 executable and kernel into
your Vinix home directory, then run the command with host administrator
privileges.

```sh
scp vinix-kernel-reload vinix.elf alex@vinix:
ssh -t alex@vinix 'sudo ./vinix-kernel-reload ./vinix.elf'
```

Use `--load ./vinix.elf` to validate and stage the ELF without stopping the
system. Use `--execute` to start the staged image or `--unload` to discard it.
Loading or executing an image requires effective UID 0 and `CAP_SYS_BOOT`
in the initial user namespace, with a securelevel of 0 or lower.

The M1 path supports the bootloader's framebuffer. Boot with
`vinix.apple_dcp=0` to keep that configuration. The loader refuses reload
if native DCP acquired its DMA mappings, including during an incomplete
display probe. It stops the M1 AGX firmware, speaker DMA, ANS storage and
BCM4378 network DMA before handing memory to the replacement. Firmware
scanout continues using the reserved framebuffer.

The utility is in `tools/kernel-reload/main.v`. To build a static AArch64
binary from a development host with the repository's musl toolchain, set
`VINIX_AARCH64_SYSROOT` to the sysroot containing `include` and `lib`.

```sh
v -os linux -arch arm64 -gc none -d no_backtrace -d no_segfault_handler \
  -o /tmp/vinix-kernel-reload.c tools/kernel-reload/main.v
clang --target=aarch64-linux-musl --sysroot="$VINIX_AARCH64_SYSROOT" \
  -L"$VINIX_AARCH64_SYSROOT/lib" -static -O1 -D_GNU_SOURCE -fuse-ld=lld \
  -o vinix-kernel-reload /tmp/vinix-kernel-reload.c -lm -lpthread
```

The ELF staging and QEMU handoff checks are in
[tests/warmboot](../tests/warmboot/README.md).
