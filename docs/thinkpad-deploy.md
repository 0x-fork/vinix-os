# Deploy Vinix to a ThinkPad over SSH

Run the script from the Vinix checkout. It needs V, `xorriso`, OpenSSH, and
`shasum` on the workstation. On macOS it uses Homebrew's amd64 musl
cross-compiler when available. On Linux x86-64 it uses `cc`. Set `CC_AMD64`
to select a different compiler.

The ThinkPad must be running Linux x86-64 in 64-bit UEFI mode with Secure Boot
off. The installer uses GNU coreutils and tar, util-linux, udev, e2fsprogs,
dosfstools, and efibootmgr. Use an SSH login with sudo rights on the ThinkPad.
The laptop's SSH host key must already be verified.

1. Inspect the disk and copy its whole-disk `PTUUID`.

   ```sh
   ./deploy-to-thinkpad.sh inspect USER@THINKPAD /dev/nvme0n1
   ```

2. Use the amd64 ISO and its SHA-256 from the verified release checksums, or
   supply a locally built desktop ISO. Deploy to the disk you inspected.

   ```sh
   ./deploy-to-thinkpad.sh install ADMIN@THINKPAD /dev/nvme0n1 DISK_UUID \
       /path/to/vinix-amd64.iso ISO_SHA256
   ```

3. After installation, restart the laptop and select **Vinix** from the
   ThinkPad's **F12** boot menu. The existing default entry stays first.

The script selects the largest MiB-aligned free extent and creates a 64 MiB
`Vinix Boot` partition and a `Vinix System` partition of at least 4 GiB. It
prepares both filesystems in `/var/tmp` on Linux before it changes the GPT.
Allow room there for the uploaded archives, the unpacked system, and a sparse
filesystem image. The script prints the location of the saved partition
table before it writes anything to the target disk. It refuses an existing
primary Vinix installation so a rerun cannot erase its files.

## Install from a local administrator session

Create the bundle on the workstation if SSH is unavailable to the target
administrator. Transfer the directory to a location owned by that
administrator on the ThinkPad.

```sh
./deploy-to-thinkpad.sh bundle /path/to/vinix-amd64.iso ISO_SHA256 /path/to/new-bundle
```

In the trusted copy of that directory on the ThinkPad, verify the upload and
run the installer with the disk UUID from the inspection.

```sh
sha256sum -c SHA256SUMS &&
    sudo flock -n /run/vinix-thinkpad-deploy.lock ./install /dev/nvme0n1 DISK_UUID "$PWD"
```

If a failure occurs after the GPT is written, inspect the saved table and new
partition UUIDs before making further changes. If both partition images were
verified and only firmware registration failed, the ThinkPad firmware can
also boot `EFI/BOOT/BOOTX64.EFI` from the **Vinix Boot** partition.

## ThinkPad T14 Gen 2 Ethernet

The tested T14 Gen 2 Intel has an I219-V at `0000:00:1f.6`, PCI ID `8086:15fc`.
The Vinix e1000 driver uses the Tiger Lake PCH MAC and PHY sequences from
Linux 6.6.157 `e1000e`, adapted to Vinix MMIO and timing. The native driver
uses extended receive descriptors on the I219-V. It starts DHCP when the
controller reports carrier and publishes link changes while it polls the ring.

Connect a cable and boot Vinix. Run `ip link show eth0`, `ip addr show eth0`
and `grep 'I219-V' /proc/bootlog` to check binding, carrier and the address.
The traditional Intel PCI adapters retain their existing descriptor format.

The C register-sequence fixture checks the firmware and direct PHY paths,
DMA quiescence, setup errors and the descriptor mode. Run it with:

```sh
work=$(mktemp -d)
cc -std=c99 -Wall -Wextra -Werror -c kernel/c/e1000e_i219.c -o "$work/i219.o"
v -enable-globals -ldflags "$work/i219.o" -stats tests/e1000e/phy_test.v
```

The x86-64 and AArch64 builds and the x86-64 QEMU `network-interfaces` and
`iommu-intel` tests passed with the changes based on `d0a211f5d`. The build and
test evidence is under `~/.local/state/vinix/thinkpad-lan.rgRcWzCx`.
The ThinkPad's carrier and DHCP still need an on-hardware check.

### Unchanged Linux driver audit

Run the full upstream compile audit against the pinned Linux sources with:

```sh
build-support/run-v-tool.sh tests/linuxkpi/upstream_source.v fetch
build-support/run-v-tool.sh tests/linuxkpi/audit_e1000e.v
```

The initial audit based on `b3c3f1773` compiled 0 of 11 units. Its default
kernel passed QEMU's `network-interfaces` test with an emulated e1000.
With `LINUXKPI=1`, the same scenario hit the native maskable IRQ context
self-test panic on both the baseline and updated kernel. The audit and QEMU
logs are in `~/.local/state/vinix/thinkpad-i219.6L6tMJfh` on the test workstation.

The standalone LinuxKPI driver now has separate build and QEMU qualification
instructions. [Unchanged Linux e1000e on Vinix](e1000e.md)
