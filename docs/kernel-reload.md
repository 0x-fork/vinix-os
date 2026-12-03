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

The loader reads the ELF into virtually contiguous memory backed by
individual pages. Supported kernels reserve two 32 MiB regions before
starting userspace for the replacement kernel, its page tables and handoff
data. An image that exceeds the reserved space still needs a suitable
contiguous allocation when staged.

On M1, the loader stops the native panel worker and waits for RTKit to
acknowledge that DCP has quiesced. It removes the old kernel's DCP and PIODMA
mappings, restores the original DART tables, and verifies translation cache
invalidation. The bootloader's framebuffer and scanout mappings are
preserved. The replacement can initialize native DCP from the inherited
boot command line. If shutdown or invalidation fails, the loader aborts and
native panel controls may stay offline.
The running kernel needs this DCP handoff support when native DCP is enabled.
The loader also stops the M1 AGX firmware, speaker DMA, ANS storage and
BCM4378 network DMA before handing memory to the replacement.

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
