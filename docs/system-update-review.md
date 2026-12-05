# Review, stage, select and check a signed system image candidate

`vinix-system-update` reviews a local release directory on a workstation and
can stage the approved assets for maintenance.
Record the target architecture and installed release from the target machine.
`vinix-admin updates status` displays its installed release tag. Obtain the
expected release tag, full source commit ID, and trusted OpenSSH allowed
signers through the release workflow. [Signed release verification](release-management.md#verify-a-signed-release)

Build the tool from a trusted checkout with V. The verifier invokes the
workstation's `ssh-keygen`.

```sh
v -cc cc -path '@vlib|@vmodules|.|tools/accounts' \
    -o /tmp/vinix-system-update tools/system-update
```

Keep `SHA256SUMS`, `SHA256SUMS.sig`, and the ISO and image inventory for the
target architecture in one directory. Include the package receipt when the
image inventory references one. Pass `x86_64` or `aarch64` as the target
architecture even when the review workstation has a different architecture.

```sh
/tmp/vinix-system-update review "$release_directory" "$allowed_signers" \
    x86_64 "$installed_tag" "$expected_tag" "$expected_commit"
```

The command authenticates the release checksum list as `vinixorg/vinix`, compares
the declared installation marker, architecture, and commit with the selected
release, and hashes all bytes of the selected ISO. A referenced package
receipt must match its authenticated digest and identify the same ISO and
architecture. Dated stable and preview releases must advance within the
target's existing channel. For releases on the same day, `-2`, `-3`, and
later suffixes are compared numerically.

For releases signed before the repository move, the verifier also accepts
`vlang/vinix` when the allowed-signers file authorizes that principal and
the signed image inventory names the same repository.

The JSON review includes both tags, the release commit, the chosen asset
lengths and hashes, and a fingerprint that binds the review to the trust
file and release checksums. To confirm the review again with current target
information, pass the approved fingerprint followed by the same arguments.

```sh
/tmp/vinix-system-update check "$approved_fingerprint" \
    "$release_directory" "$allowed_signers" \
    x86_64 "$installed_tag" "$expected_tag" "$expected_commit"
```

## Stage an approved candidate

Choose a new cache directory inside an existing directory owned by the
invoking user and protected from other writers. Use a local filesystem on a
macOS or Linux workstation that supports exclusive atomic directory rename
and directory flushes. Allow free space for the complete selected ISO and its
metadata.

```sh
/tmp/vinix-system-update stage "$approved_fingerprint" \
    "$release_directory" "$allowed_signers" \
    x86_64 "$installed_tag" "$expected_tag" "$expected_commit" "$new_cache_dir"
```

The command stages the selected ISO and image inventory, its package receipt
when present, and the original checksum list and signature. It verifies the
copied bytes with the supplied signer file, confirms the approved fingerprint,
and publishes the complete cache in one rename. The cache directory has mode
`0700`, and its files have mode `0600`. Keep the allowed-signers file in its
trusted location for later checks.

An existing destination is refused. If a copy or validation fails, or SIGINT
or SIGTERM interrupts preparation, the command removes the unpublished stage.
After an abrupt termination, a private `.vinix-update-*` sibling can be left
behind. Remove it once the associated staging process has exited. If a
post-publication flush fails, inspect and recheck the destination before
retrying.

Before using the cache, rerun `check` with the current installed release tag and
the trusted signers.

```sh
/tmp/vinix-system-update check "$approved_fingerprint" \
    "$new_cache_dir" "$allowed_signers" \
    x86_64 "$installed_tag" "$expected_tag" "$expected_commit"
```

Use the verified cache to prepare installation media. A prepared UEFI ext2
installation can keep the current kernel and root while you install the
candidate into an alternate partition pair. Select either system in firmware.
[Alternate system installation](iso-partition-install.md#install-a-candidate-alongside-the-current-system)

See the installed system maintenance guidance for backups and other layouts.
[Installed system maintenance](release-management.md#maintain-an-installed-system)

## Compare two approved boot archives

Keep the JSON from each `review`, the separately approved fingerprints, and
both private staged caches. The caches can come from different review bases.
They must target the same architecture and release channel and use the same
allowed signers.

```sh
/tmp/vinix-system-update compare-images "$allowed_signers" \
    "$before_cache" "$before_review" "$before_fingerprint" \
    "$after_cache" "$after_review" "$after_fingerprint"
```

The workstation authenticates both signed checksum lists and hashes both complete
ISOs before comparing the archive member lists in their signed image inventories.
It checks the saved reviews against the two approved fingerprints and the
reverified release metadata. It needs only local files and leaves both caches intact.

The JSON report includes both verified reviews and the added, removed, and
changed member counts. `changes` is ordered by archive path. Each row includes
the applicable `before` and `after` member metadata, such as file size and
SHA-256, ownership, mode, link target, or device numbers. Zero or empty optional
member fields can be omitted. Exit status zero means the comparison succeeded,
including when there are differences. Failures produce no comparison JSON.
The report covers the boot archive represented in the signed image inventories.

### Export boot archive change counts

Use the same approved inputs to produce a shareable summary from local files.

```sh
/tmp/vinix-system-update export-image-changes "$allowed_signers" \
    "$before_cache" "$before_review" "$before_fingerprint" \
    "$after_cache" "$after_review" "$after_fingerprint" > image-changes.json
```

After successful verification, stdout contains only the JSON fields `format`
(version `1`), `added`, `removed`, and `changed`. The three counts use the same
archive member comparison as `compare-images`. The export omits member paths,
hashes, approval fingerprints, and release identities. Verification failures
exit nonzero with empty stdout and a local diagnostic on stderr.

### Boot archive count export qualification

Revision `20962e4692b35c9c814dbedeb853e41d28023e89` verified the retained signed
x86-64 previews in both directions. The exact format-1 output reported two
changed members and zero additions or removals. A self-comparison returned
three zero counts. The detailed comparison matched the earlier qualified
report byte for byte. A wrong approval and same-length edits to the ISO and
its signed inventory each exited with status `1` and empty stdout. All eleven
original inputs matched their historical pins before and after the replay.

Six native test files passed on APFS, and all five system update test files
passed with AddressSanitizer and UndefinedBehaviorSanitizer. The native
comparison test checked the exact export schema with nonzero counts in all
three categories. An existing trial-media check failed on the HFS+ RAM volume
on both the baseline and the new revision.

Replay with the retained `section18-compare-images.WmgJrY` workspace and a
fresh state directory.

```sh
v -cc clang -path '@vlib|@vmodules|.|tools/accounts|build-support' run \
    tests/system-update-review export-image-changes "$vinix_system_update" \
    "$retained_comparison" "$new_state"
```

The complete new replay evidence and its inventory were verified in
`~/.local/state/vinix/section18-image-counts.qKdeD6/section18-boot-image-change-export.20261203.tar.gz`,
SHA-256 `e99e9d4ddb4ce53223dd477b5854c1f53f0be0be5f004d06c82935ec91dc2228`.
The original signed inputs remain in the retained comparison archive below.

### Boot archive comparison qualification

The macOS workstation build from `9fed9116e302b106a755ec4096cfd2f449485745`
compared the retained `iso-preview-2026-12-01` and `iso-preview-2026-12-02`
x86-64 fixture images with OpenSSH verification. The report identified only
`/.vinix-image-id` and `/etc/vinix-release` as changed. The reverse comparison
swapped their values, and comparing the same image returned zero changes.
The command refused a mismatched approval pin, a same-length ISO edit and a
modified signed inventory without emitting a report. All eleven retained
inputs matched the original qualification inventory after the replay.

Seven native test files passed, including an AArch64-target synthetic signed
comparison with package receipts. The four system update test files also
passed with AddressSanitizer and UndefinedBehaviorSanitizer.

The evidence archive is
`~/.local/state/vinix/section18-compare-images.WmgJrY.tar.gz`, SHA-256
`70300329c846627576ddd5e90a28d3997c6f00a7c155507e6b72f1461af1513a`.
Its verified inventory covers the signed assets, saved approvals, executable
and reports, and was checked against the complete retained workspace.

## Compare two approved package selections

Use the saved reviews, separately approved fingerprints, and private staged
caches for two releases in the same architecture and channel. Both releases
must carry signed package receipts and use the same allowed signers file.

```sh
/tmp/vinix-system-update compare-packages "$allowed_signers" \
    "$before_cache" "$before_review" "$before_fingerprint" \
    "$after_cache" "$after_review" "$after_fingerprint"
```

The workstation rechecks both release signatures, complete ISO digests,
approved reviews, and receipt bindings using local files. The JSON report
includes both verified reviews, the before and after configuration and
deployment digests, and the added and removed application IDs. Publisher
changes are ordered by publisher ID within each list. Changed publishers
include both pins, so a key, sequence, index digest, payload size, or
reviewed origin change is visible. Applications are ordered by ID. A
configuration-only receipt can have an empty deployment digest and no
applications or publishers. Exit status zero means the comparison succeeded,
including when there are changes. A missing or invalid receipt produces no
comparison JSON.

The report compares the package selections attested by the release receipts.
Use `package-receipt verify-receipt` to check the package files inside an ISO.
[Release package verification](release-management.md#verify-an-image-and-its-inventory)

### Export signed package change counts

Use the same approved inputs to produce a shareable summary of the package
selections verified from both signed receipts.

```sh
/tmp/vinix-system-update export-package-changes "$allowed_signers" \
    "$before_cache" "$before_review" "$before_fingerprint" \
    "$after_cache" "$after_review" "$after_fingerprint" > package-changes.json
```

The format-1 JSON reports `applications_added`, `applications_removed`,
`publishers_added`, `publishers_removed`, and `publishers_changed`. The
`configuration_changed` and `deployment_changed` booleans compare the two
receipt digests, including a transition from an empty deployment to a
populated one. Zero counts and false comparisons appear explicitly. The
summary omits selection IDs, publisher pins, digests, and release identities.
Verification failures exit nonzero with empty stdout.

#### Signed package change export qualification

Revision `9e24bae16` verified the two retained signed package selections
for AArch64 and x86-64. Each forward export counted seven added applications
and one added publisher. The reverse checks counted their removals. Each
self-comparison returned zero counts and false change flags. A wrong approval
and a same-length edit to the signed receipt each exited with status 1 and
empty stdout on both architectures. Both detailed reports matched the earlier
qualified output byte-for-byte. The complete signed inputs matched their
original archive before and after the replay. The signed boot archive export
passed its x86-64 regression replay as well.

Six native test files passed on APFS. All five system update test files
passed again with AddressSanitizer and UndefinedBehaviorSanitizer. The
existing trial selector fixture also reproduced its previously documented
failure on the HFS+ RAM volume.

Replay with the extracted `section18-compare-package-receipts.k5TNKu`
archive and a fresh state directory.

```sh
v -cc clang -path '@vlib|@vmodules|.|tools/accounts|build-support' run \
    tests/system-update-review export-package-changes "$vinix_system_update" \
    "$retained_package_comparison" "$new_state"
```

The new replay and the full restored inventory were verified in
`~/.local/state/vinix/section18-package-change-counts.tUTqeo/package-change-counts.tar.gz`.
Its SHA-256 is
`fe6b13127fe789039473a1773b6c61ca54c7480e5f713ca8571e05610d912b20`.
The original signed inputs remain in the retained comparison archive below.

### Signed package comparison qualification

Revision `e4a13b52bcaad86c3bd46892a87bb8cbe5429ff0` passed nine native test
files and all five system update test files under AddressSanitizer and
UndefinedBehaviorSanitizer. The native tests checked missing and malformed
receipts, changed publisher pins, a mismatched approval and a same-length
receipt edit. The previous signed boot archive comparison reproduced its
earlier report byte for byte.

The workstation replay created local signed release fixtures around the
retained configuration-only and mixed-catalog ISOs for both architectures.
Each forward comparison found seven selected applications and one publisher.
Each reverse comparison removed the same selections. Both directions
matched the configuration and deployment digests from the retained receipts.
All eight ISO and receipt inputs matched their historical inventory before
and after the replay. [Earlier ISO receipt verification](../tests/packages/image-requirements-check.md#verify-a-downloaded-iso-against-its-package-receipt)

The replay accepts directories with `aarch64` and `x86_64` subdirectories
containing `image.iso` and `receipt.json`. Supply the configuration-only
inputs first and the populated inputs second.

```sh
v -cc clang -path '@vlib|@vmodules|.|tools/accounts|build-support' run \
    tests/system-update-review compare-packages "$release_signature" \
    "$vinix_system_update" "$configuration_only" "$mixed_catalog" "$new_state"
```

The complete retained workspace matched the verified archive
`~/.local/state/vinix/section18-compare-package-receipts.k5TNKu.tar.gz`,
SHA-256 `edca6b52ee68db143770306709c1e949addfb43f2d359c58a9539b802fc1afed`.

## Select and restore separate trial media

Keep a trial media directory of mode `0700` owned by the workstation user.
Use one directory per target architecture. Stage each approved image under
the name `generation-FINGERPRINT` inside that directory.

```sh
mkdir -m 700 "$media_dir"
/tmp/vinix-system-update stage "$approved_fingerprint" \
    "$release_directory" "$allowed_signers" \
    x86_64 "$review_base_tag" "$expected_tag" "$expected_commit" \
    "$media_dir/generation-$approved_fingerprint"
```

Select the staged generation with its original review arguments.

```sh
/tmp/vinix-system-update select-media "$approved_fingerprint" \
    "$media_dir" "$allowed_signers" \
    x86_64 "$review_base_tag" "$expected_tag" "$expected_commit"
```

The command verifies the staged signature, assets and review fingerprint
before replacing the relative `boot.iso` link in one rename and flushing
its directory. It preserves both the selected image and the earlier caches.
Cancellation before publication preserves the previous selection. The JSON
includes the stable path, selected target and previous target so the operator
can record which image was selected. After an abrupt interruption, a private
`.vinix-media-*` sibling may remain and can be removed after the process exits.
If the final directory flush fails, inspect the selector and reselect an
approved generation.

Attach `boot.iso` as read-only optical media to a fresh virtual machine with
firmware for the target architecture. Expose only the trial media and choose
**Try Vinix** for the live boot. Preserve the previous generation and its
review arguments. To restore it for the next boot, repeat `select-media`
with that generation's approved fingerprint, original review base, tag and
commit. Each selection checks the retained bytes again. Keep the staged
generations intact while using their media. This workflow switches separate
boot media.

## Verify the live trial boot

Generate a fresh challenge on the workstation after selecting a generation.
Keep it with that selection and use a new one for each boot, including a
restored generation.

```sh
challenge=$(/tmp/vinix-system-update boot-challenge)
```

After **Try Vinix** starts, pass the challenge to the guest's administrative
CLI. The command runs as the caller and needs only read access to the live
root. Copy its single JSON line back to the workstation as `receipt.json`.

```sh
vinix-admin updates trial-receipt "$challenge"
```

On the workstation, use the original selection arguments and your locally
recorded challenge. Keep the approved generation selected throughout the
boot and check.

```sh
/tmp/vinix-system-update check-boot "$approved_fingerprint" \
    "$media_dir" "$allowed_signers" \
    x86_64 "$review_base_tag" "$expected_tag" "$expected_commit" \
    "$challenge" receipt.json
```

The check verifies the current `boot.iso` target, full ISO bytes and release
signature again. It requires the guest to report a Vinix RAM root, the expected
release and machine architecture, and the challenge. It compares the guest's
SHA-256 measurements of `/.vinix-image-id`, `/etc/vinix-release` and `/sbin/init`
with the corresponding regular files in the signed image inventory. The
command prints the verified review and the guest observations as JSON.

The receipt covers the three measured files and depends on trusted access to
the booted guest. A host with a compromised guest or console needs a separate
attestation mechanism. For a previous release without the receipt command, use
a compatible `vinix-admin` built from a trusted checkout and run it inside the
guest, leaving the measured files intact.

## Verify an installed UEFI slot

Review and stage the candidate as above. Recheck the approved cache before
preparing the installer, then use its exact ISO bytes to install the alternate
slot. Before rebooting, record the GPT UUID of the **Vinix Boot B** EFI
partition. Detach the installer and select that EFI partition in firmware.
[Alternate system installation](iso-partition-install.md#install-a-candidate-alongside-the-current-system)

Generate a fresh `boot-challenge` on the workstation and give it to the
running system. Copy the resulting JSON line to `installed.json` through a
trusted connection to that system. The command uses the caller's read access.

```sh
vinix-admin updates installed-receipt "$challenge"
```

Check the report using the original review base tag, selected staged cache,
and the recorded EFI partition UUID.

```sh
/tmp/vinix-system-update check-installed "$approved_fingerprint" \
    "$new_cache_dir" "$allowed_signers" \
    x86_64 "$review_base_tag" "$expected_tag" "$expected_commit" \
    "$challenge" "$esp_partuuid" installed.json
```

The verifier authenticates the cache and complete ISO again. It checks the
challenge, release, architecture, ext2 root and EFI UUID, then compares the
release marker, source image marker and init executable with the signed
inventory. The guest reads the GPT disk, EFI partition and system partition
UUIDs that the kernel publishes after checking the disk boot. The installer keeps
the original ISO marker in `/.vinix-source-image-id` for this comparison.
The receipt depends on trusted access to the running guest. It covers these
three files and the reported slot identity.

To require all three GPT identifiers, record the disk UUID and the partition
UUID of **Vinix System B** in your partitioning tool before booting the
candidate. Append `--slot-uuids "$disk_uuid" "$root_partuuid"` after the
receipt path. The existing `esp_partuuid` argument identifies **Vinix Boot B**.
Use the root partition's UUID from the GPT table. The workstation refuses a
receipt if any pinned identifier differs. Without the option it requires the
expected EFI UUID and validates the other UUIDs as part of the reported slot.

The option has the same trailing position on the local and SSH installed
checks, the desktop health observers, and the two health-gated promotion
commands. A mismatched slot prevents subsequent health requests and
publication of promoted firmware. For managed trials, supply the pins when
launching `vinix-vm trial-slot`.

This command requires a disk boot of a prepared ext2 slot with the retained
source marker. When rolling back to a slot installed with this feature, use
a new challenge, the older release's reviewed cache and that slot's EFI UUID.
Firmware can also boot an older installation created before receipt support.

### Verify the installed slot over SSH

`check-installed-ssh` retrieves the disk-only receipt directly from a named
host in the fleet inventory. Use this command when the installed slot is
reachable over SSH and the desktop has yet to provide first-frame evidence.
The named account must be able to read the installed receipt.

```sh
/tmp/vinix-system-update check-installed-ssh "$approved_fingerprint" \
    "$new_cache_dir" "$allowed_signers" \
    x86_64 "$review_base_tag" "$expected_tag" "$expected_commit" \
    "$challenge" "$esp_partuuid" fleet.tsv desktop-host \
    --slot-uuids "$disk_uuid" "$root_partuuid"
```

Generate a fresh `boot-challenge` before running the check. The workstation
authenticates the staged ISO before connecting. It makes one request to
`vinix-admin updates installed-receipt` over pinned OpenSSH with a ten-second
timeout. The verifier checks the returned challenge, release, architecture,
prepared ext2 slot and signed measurements, then rechecks the staged cache
identity. Success returns the same JSON as `check-installed`.
[Fleet inventory format](fleet-deployment.md) · [SSH installed-slot qualification](../tests/installed-health-ssh/README.md#disk-only-installed-slot-ssh-qualification)

### Verify desktop first-frame readiness

Before restarting into the candidate, read the current kernel UUID through
your trusted management connection and save it on the workstation.

```sh
cat /proc/sys/kernel/random/boot_id
```

Create a fresh challenge for the candidate boot. On the new installed
system, run the readiness command with root credentials. Transfer its
single JSON line as `ready.json` through the trusted connection.

```sh
vinix-admin updates installed-ready "$challenge"
```

The command succeeds when the root-private journal contains the boot
helper's desktop first-frame event for the current kernel UUID. It includes
the normal installed measurements and GPT slot identity. It keeps other
journal contents private. If the probe has not recorded the first frame,
the command exits with an error and prints no receipt. An earlier boot's
event cannot satisfy the probe.

```sh
/tmp/vinix-system-update check-installed-ready "$approved_fingerprint" \
    "$new_cache_dir" "$allowed_signers" \
    x86_64 "$review_base_tag" "$expected_tag" "$expected_commit" \
    "$challenge" "$esp_partuuid" "$previous_boot_id" ready.json
```

The verifier uses the signed cache and the installed-slot checks described
above, then requires the expected first-frame condition and a kernel UUID
different from the saved one. The condition represents the boot helper's
console graphics observation. Receipt verification relies on trusted guest
access.

#### Verify first-frame readiness over SSH

`check-installed-ready-ssh` retrieves and verifies the first-frame receipt
from one host in a fleet inventory. Use the same challenge, EFI partition
UUID, previous boot UUID and approved cache as in the local receipt check.
The pinned SSH account must be able to run `vinix-diagnostics installed-ready`
for the installed desktop.

```sh
/tmp/vinix-system-update check-installed-ready-ssh "$approved_fingerprint" \
    "$new_cache_dir" "$allowed_signers" \
    x86_64 "$review_base_tag" "$expected_tag" "$expected_commit" \
    "$challenge" "$esp_partuuid" "$previous_boot_id" fleet.tsv desktop-host 30
```

The workstation verifies the signed cache before connecting. It retries a
pending first frame or a connection still starting for up to the specified
1 to 120 seconds. Success returns the same JSON as `check-installed-ready`.
The proof covers the first frame and verified boot identity. Use the health
observer when the operator also needs evidence of desktop responsiveness.

### Verify live health on the installed slot

After obtaining `ready.json`, generate a separate challenge on the
workstation with `vinix-system-update boot-challenge`. Send this challenge
to the account that owns the candidate's running desktop, then collect the
command's standard output as `health.json` over the trusted connection.

```sh
vinix-admin diagnostics desktop-health-receipt "$health_challenge"
```

```sh
/tmp/vinix-system-update check-installed-health "$approved_fingerprint" \
    "$new_cache_dir" "$allowed_signers" \
    x86_64 "$review_base_tag" "$expected_tag" "$expected_commit" \
    "$challenge" "$esp_partuuid" "$previous_boot_id" ready.json \
    "$health_challenge" health.json
```

The verifier checks the signed installed inventory, the expected slot and
first-frame receipt, the separate health challenge, and a `responsive`
result for the same boot UUID. The receipt reports one observation.
Generate a new challenge for each sample and authenticate the connection
used to collect both receipts. Operators control resets and permanent
slot promotion. The offline OVMF tool can stage a reviewed persistent boot
order for a verified x86-64 QEMU slot.
[Desktop health](administration.md) · [Reviewed slot promotion](iso-partition-install.md#promote-a-verified-slot-for-future-x86-64-qemu-boots)

### Observe installed desktop health over SSH

Use the same `ready.json` and review inputs to collect a short health
observation from one named host in a fleet inventory. Set its SSH account
to the ordinary user who owns the running desktop. The workstation needs
non-interactive SSH credentials for that account.
[Fleet inventory format](fleet-deployment.md)

```sh
/tmp/vinix-system-update observe-installed-health "$approved_fingerprint" \
    "$new_cache_dir" "$allowed_signers" \
    x86_64 "$review_base_tag" "$expected_tag" "$expected_commit" \
    "$challenge" "$esp_partuuid" "$previous_boot_id" ready.json \
    fleet.tsv desktop-host
```

The command verifies the signed cache and first-frame receipt before opening
an SSH connection. It authenticates the selected host with its inventory
key and sends a fresh challenge for each of three requests. Each request
has a ten-second timeout and starts at least three seconds after the
previous reply.

On success, one JSON result includes the pinned endpoint, verified
installed receipt, and all three responsive receipts with monotonic
request and reply times in milliseconds since sampling began. A
nonresponsive state, different boot UUID, bad challenge, or SSH failure
ends the observation with an error. Use the result when deciding whether
to keep or roll back the candidate. An x86-64 QEMU workstation can stage
an approved promotion or select it for the next launch in the same
invocation that collects these samples.
[SSH observation qualification](../tests/installed-health-ssh/README.md), [health-gated promotion](iso-partition-install.md#stage-a-promotion-after-checking-live-health), [verified template selection](iso-partition-install.md#verify-health-and-select-the-next-template)

#### Collect readiness and health together

For a running installed slot with `vinix-diagnostics installed-ready`, use
one read-only observation to retrieve both kinds of evidence over pinned SSH.
Supply the expected EFI partition UUID, the UUID of the previous boot, and
a fresh boot challenge.

```sh
/tmp/vinix-system-update observe-installed-health-ssh "$approved_fingerprint" \
    "$new_cache_dir" "$allowed_signers" \
    x86_64 "$review_base_tag" "$expected_tag" "$expected_commit" \
    "$challenge" "$esp_partuuid" "$previous_boot_id" fleet.tsv desktop-host 30
```

After verifying the local signed cache and inventory, the workstation waits
up to the specified 1 to 120 seconds for the guest's first-frame receipt.
It retries an unpublished first frame or an SSH connection still starting.
The receipt must match the challenge, signed installed measurement, expected
slot and a different boot UUID from the previous boot. The same pinned
endpoint then answers the three health challenges for that verified boot.
The command returns the standard observation JSON.

### Confirm a managed VM trial

Start the one-shot trial with `vinix-vm trial-slot`. When the installed guest
includes `vinix-diagnostics installed-ready`, the workstation can collect
readiness and health over the desktop account's pinned SSH connection.
[Managed QEMU virtual machines](../tools/development/virtual-machines.md)

```sh
/tmp/vinix-system-update confirm-managed-trial-ssh "$approved_fingerprint" \
    "$new_cache_dir" "$allowed_signers" \
    x86_64 "$review_base_tag" "$expected_tag" "$expected_commit" \
    "$vm_state" fleet.tsv desktop-host
```

The workstation checks the signed cache first. It retries a missing first-frame
stamp or an SSH connection still starting, within the trial's remaining time.
The root boot helper publishes the boot UUID when the desktop reaches its first
frame. The SSH command uses this stamp to return a receipt with the active
ticket's challenge. Readiness and all three health samples use the same pinned
endpoint. The result includes the receipt and readiness attempt count.

An operator who collects the receipt through a trusted guest root console can
submit it explicitly. Read the challenge from `$vm_state/slot-trial.json` and
run `vinix-admin updates installed-ready CHALLENGE` in the guest.

```sh
/tmp/vinix-system-update confirm-managed-trial "$approved_fingerprint" \
    "$new_cache_dir" "$allowed_signers" \
    x86_64 "$review_base_tag" "$expected_tag" "$expected_commit" \
    "$vm_state" ready.json fleet.tsv desktop-host
```

Both confirmation commands take the challenge, candidate EFI partition and
previous boot UUID from the active ticket. When the manager was launched
with `--slot-uuids`, they require matching GPT disk and root partition UUIDs
before requesting health. They check the signed image and then collect
three responsive SSH samples from the verified boot. The sample requests
reserve time for the three-second spacing within the controller's deadline.
Confirmation requires that the private state directory and the ticket still
identify the same trial when sampling finishes.

The JSON result includes the ticket and all three observations. Confirmation
keeps the current trial guest running. To make the candidate the default for
future boots, review and select a persistent template separately.
[Verify health and select the next template](iso-partition-install.md#verify-health-and-select-the-next-template)

The native checks for revision `5873a83aa` exercised late and duplicate
confirmation, replacement of the state directory, and a timely marker read
after the deadline. The trial command refused a window too short for three
samples before opening the inputs. The existing loopback OpenSSH fixture
also passed the standalone observer's cadence, replay and trust checks.
The tool, logs and input pins are in
`~/.local/state/vinix/section18-slot-confirmation.d5YIcm`. Its verified sibling
inventory has SHA-256
`0677b2681ee6710c92db45d1ea104115fad69b22e964d9c301956a2536e85471`.

## Qualification

The focused test requires `ssh-keygen` and `xorriso`. It signs disposable ISO
bundles and checks both architectures, same-day ordering, stale fingerprints,
changed assets, omitted receipts, and identity mismatches. It also checks cache
contents and permissions, insufficient disk space, cancellation after copying
starts, a concurrent destination claim, and corruption. The original release
signature suite exercises the shared verifier with the existing CLI.

```sh
v -cc cc -path '@vlib|@vmodules|.|tools/accounts' test \
    tools/system-update build-support/isoboot/releasesignature
```

The integration fixture captures and verifies both image inventories with the
release's image manifest tool, signs their common checksum list, and runs
review, check, and stage. It moves the source bundle aside and verifies both
independent caches against their approved fingerprints. Build the image
manifest and signature tools and pass their executable paths to the fixture.
[Release management](release-management.md)

```sh
v -cc cc -path '@vlib|@vmodules|.|tools/accounts|build-support' run \
    tests/system-update-review "$image_manifest" "$release_signature" \
    /tmp/vinix-system-update "$new_fixture_directory"
```

The trial media fixture uses the same release tools and a built Vinix kernel.
It assembles optical images with the production ISO builders, runs select and
restore, and starts each fresh UEFI guest from the same read-only optical
path. Each guest requests its challenge over a private serial socket and
captures the receipt with `vinix-admin`. The workstation verifies the three
boots and rejects reused challenges, a receipt for an unselected image and a
previous generation's image-ID measurement.

```sh
v -cc cc -path '@vlib|@vmodules|.|tools/accounts|tests/hardware-platform' run \
    tests/system-update-media /tmp/vinix-system-update "$image_manifest" \
    "$release_signature" "$x86_64_kernel" "$new_media_fixture_directory"
```

The fixture defaults to x86-64. For AArch64, pass the AArch64 kernel and
append `--arch aarch64`. The AArch64 run uses the patched Limine EFI loader
at `boot-image/limine-bin/BOOTAA64.EFI` or at `VINIX_AARCH64_ISO_EFI` when
set. Both runs use the hardware test suite's compiler and emulator options.
[Hardware platform tests](../tests/hardware-platform/README.md)

Revision `98dd8f17a` passed the two review cases and the existing release
signature test. The integration fixture verified signed x86-64 and AArch64
ISO bundles and produced byte-identical reviews before and after fingerprint
approval. The bundles used minimal ISO files and a disposable workstation key.

The complete fixture workspace, binaries and test logs are retained in
`~/.local/state/vinix/section18-system-update.LFrUST`. Its verified adjacent
`.inventory.json` has SHA-256
`c19b84e1071e6e57be49fb57891d705af97af5250520c93a5088395a1ef7ea83`.

Revision `ae72903e6` passed the focused staging and shared signature suites
on macOS with APFS. Using the release tools, the fixture generated and signed
both x86-64 and AArch64 image inventories, staged only the selected assets,
and produced byte-identical checks from each cache after moving the source
bundle. V also generated C for the Linux target.

The fixture workspace, binaries, and logs are retained in
`~/.local/state/vinix/section18-update-stage.bb2tRm/evidence.tar.gz`. The
complete archive was checked against the original workspace. Its SHA-256 is
`643ff3ffd3bfbfd17cd931ed7e20ce9030637cfbffeee7efcdb7f4b0c935f695`.

Revision `1e46a10d6` passed signed trial media selection and restoration with
x86-64 and AArch64 image inputs on macOS. The focused tests checked
cancellation after the temporary link was prepared, rejection of a same-size
ISO mutation before publication, and preservation of the earlier selection and
both retained images. V-generated x86-64 Linux code linked as a static executable.

In the x86-64 UEFI fixture, fresh guests booted the original trial, the newer
trial and the restored original through the same `boot.iso`. Each guest reported
the expected release from its initramfs and powered off. Both retained image
digests matched their signed source assets after restoration. The guests used
read-only optical media and firmware.

The complete fixture workspace was verified against the archive at
`~/.local/state/vinix/section18-trial-media/trial-media.tar.zst`. The archive
has SHA-256 `87a6aee0b1deb4fee01d2fe19ab9f185235a2eb6548c9a1796e790aeba9c6fcd`.

Revision `d28746c95` passed the focused update, administration CLI and signature
suites. The signed review and staging integration passed for x86-64 and
AArch64. The x86-64 Linux workstation tool and AArch64 guest CLI linked
statically.

Three fresh x86-64 UEFI guests booted the original, candidate and restored
original images through the same read-only optical path. Each boot ran
`vinix-admin updates trial-receipt` as UID and GID 1000. The workstation
verified all three receipts and refused stale challenges, a receipt for an
unselected generation, and a stale image-ID hash paired with the correct
candidate challenge. The test also rechecked both retained ISO hashes.

The complete fixture workspace, tool builds and logs were verified against
`~/.local/state/vinix/section18-trial-boot-receipt/trial-boot-receipt.tar.zst`.
The archive has SHA-256
`4597ad3fd378286a3e428df3e0611ffa322779f44a99c3c5bc761f681173d60d`.

### AArch64 optical trial qualification

Fixture revision `5f94d26d2` passed three read-only UEFI optical boots on
AArch64 HVF and reran all three on x86-64 TCG with the existing invocation.
For each architecture, `boot.iso` selected the original, the candidate and
the restored original. Each guest ran `vinix-admin updates trial-receipt`
as UID and GID 1000. The verifier rejected stale challenges, a receipt for
an unselected generation and a stale image-ID digest. Both staged and source
ISO bundles matched their signed checksums after the restore. The three
focused update and release signature test files also passed.

The complete fixture workspaces, input binaries and digests, source patch
and logs were verified against the archive at
`~/.local/state/vinix/section18-arm-trial-optical/signed-optical-trials.tar.zst`.
The compressed archive has SHA-256
`15b0653527503444168605095d59469d72ac91ff005e6e4827d65de8a662beac`.
