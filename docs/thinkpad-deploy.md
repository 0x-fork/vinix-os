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
