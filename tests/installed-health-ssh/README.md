# Installed desktop health over pinned SSH

The runner starts an unprivileged OpenSSH daemon on a temporary loopback
port. Its forced command returns controlled health receipts carrying the
boot UUID from the signed fixture's actual candidate readiness receipt.
The workstation runs the production observer against the retained signed
cache. A disposable agent and keys provide public-key authentication.

The fixture checks three distinct challenges at the required cadence.
It rejects a stalled sample, replay, different boot UUID, timeout,
oversized output, exit-status mismatch, invalid host key, and a stale
update approval. The wrong key and stale approval each yield zero
remote command invocations.

The same runner checks the SSH-only observation path using the retained
first-frame evidence in its forced command. It returns one pending result
before the valid receipt and can also keep readiness pending or substitute
an older boot UUID or different installed measurement. The managed path
uses a private trial ticket with the same pinned loopback endpoint.

The readiness-only command retries a pending first frame, matches the local
receipt verifier byte for byte, and issues zero desktop health requests. The
fixture also checks expiry and refusal of an altered measurement, an
unapproved image, or the wrong SSH host key.

The disk-only command uses the same signed installed measurements with a
fresh challenge. It matches the local installed-slot verifier with one
remote invocation of the installed receipt command. The fixture substitutes an
earlier challenge, a different expected EFI partition, an altered init
measurement, a second receipt, and a nonzero guest exit status. It also
checks host key and approval refusals and replaces a private cache during SSH.

The full-slot cases append `--slot-uuids` to check the expected GPT disk and
root UUIDs as well. They compare successful local and pinned SSH reports and
check that a mismatch prevents desktop health requests and firmware promotion.

Build the workstation tool and runner with V and run them with the
signed and healthy trial workspaces. Use an ordinary account that can
log into an unprivileged local OpenSSH daemon with an ephemeral key.
[Alternate slot fixture](../iso-alternate-install/README.md#supervised-live-desktop-trial)

```sh
v -prod -cc clang -path '@vlib|@vmodules|.|tools/accounts' \
    -o /tmp/vinix-system-update tools/system-update
v -prod -cc clang -path '@vlib|@vmodules|.|tests/hardware-platform' \
    -o /tmp/vinix-installed-health-ssh tests/installed-health-ssh/run.v
/tmp/vinix-installed-health-ssh /tmp/vinix-system-update \
    "$signed_slot_workspace" "$healthy_trial_workspace" "$new_state_dir"
```

Pass a fifth argument with the current `vinix-uefi-boot-once` executable
to test health-gated staging and selection. The runner compares the
promoted file to a separately staged offline file. It injects stalls,
changed firmware bytes and a concurrent template selection after sampling
begins. It also checks early refusal for stale approvals and a pending
one-shot selection.

```sh
v -cc clang -o /tmp/vinix-uefi-boot-once tools/uefi-boot-once
/tmp/vinix-installed-health-ssh /tmp/vinix-system-update \
    "$signed_slot_workspace" "$healthy_trial_workspace" "$new_state_dir" \
    /tmp/vinix-uefi-boot-once
```

Then use the alternate-slot runner's `--boot-health-staged` mode to boot
the exact staged bytes twice from a writable copy and verify fresh
first-frame receipts against the signed image and expected EFI slot.

```sh
/tmp/vinix-slot-test --boot-health-staged /tmp/vinix-system-update \
    "$signed_slot_workspace" "$healthy_trial_workspace" \
    "$new_state_dir/promote.stdout" "$cold_boot_state_dir"
```

Use `$new_state_dir/selected-cold-boot.json` in place of `promote.stdout`
to boot the working copy prepared by the combined health and selection
workflow.

Pass the compiled OVMF tool after the state directory to exercise the
template selector. The runner selects the retained original, switches to
the promoted template and boots its prepared working copy twice. Then it
restores the archived original, prepares another copy and verifies a fresh
signed receipt from the original slot.

```sh
/tmp/vinix-slot-test --boot-health-staged /tmp/vinix-system-update \
    "$signed_slot_workspace" "$healthy_trial_workspace" \
    "$new_state_dir/promote.stdout" "$new_cold_boot_state_dir" \
    /tmp/vinix-uefi-boot-once
```

## Qualification

Revision `d58a1e242` passed the native update reviewer tests and two runs
with OpenSSH 10.5p1 on macOS. The second run used independent copies of the
verified candidate cache and QEMU readiness receipts. It checked the full
observation and each error through the production command.

The retained inputs, binaries, source patch, SSH transcript and verdicts
are in `~/.local/state/vinix/section18-ssh-health.3T535F`. The independently
verified sibling inventory has SHA-256
`9183f13f32bf62afe035c7b4da9dbd7621163a6d1762471ceb8551bff26b4515`.

### Health-gated promotion qualification

Revision `be7b9943e` passed the native firmware parser, system update and
live fixture tests. The current and prior offline CLIs produced identical
one-shot and promotion reviews for the retained input. The loopback
OpenSSH fixture supplied controlled replies and staged a private VARS file
matching the prior offline tool byte for byte. Pending `BootNext` and a
stale approval failed before SSH. A stall and a firmware change during
sampling each left the output path absent.

The staged SHA-256 was
`717ff8c93094345a9bb64b45dbc8821ec28aa5dbff54bfdeaaf96d0afc5942d0`.
The x86-64 QEMU cold-boot runner verified two fresh first-frame receipts
from the candidate using a working VARS copy and a disposable disk
overlay. The staged image and retained backing disk kept their original
digests.

The source revision, tested tools, input pins, OpenSSH logs and cold boot
evidence are in `~/.local/state/vinix/section18-health-promotion.ZSxS6w`.
The verified sibling inventory has SHA-256
`5654b2a18bb1f02bd4e45569607c384e7746046bddec3dcab50206274c062059`.
The backing disk and signed cache remain in the pinned prior workspace at
`~/.local/state/vinix/section18-installed-health.f8DEBY`.

### Template selection and recovery qualification

Revision `5ae0fafed` passed the native OVMF and update tests. The selector
refused stale digests, unsafe selector targets, a locked directory and a
modified template. The working-copy command refused an existing output
path. The loopback health promotion replay produced the same promoted
bytes as the earlier qualified run.

The x86-64 TCG fixture seeded the original, selected the promoted digest,
and booted its writable copy twice. It restored the original selection,
prepared a fresh copy, and booted the original slot. Each boot returned a
new UUID and passed signed readiness verification. Both retained
templates and the signed backing disk matched their input digests.

The source patch, tool pins, boot transcripts and selector states are in
`~/.local/state/vinix/section18-ovmf-template.JgyowT`. The verified sibling
inventory has SHA-256
`d8c32dca1c360e5901ea84914a4e2d66259fcbd4c633114e2fe488861787fbda`.
The signed backing disk and promotion receipt remain in the prior
workspaces named by the retained input pins.

### Combined health and template qualification

Revision `ac155bf61` passed the native OVMF and system update tests.
The loopback OpenSSH runner used retained signed readiness evidence and
controlled broker replies. It accepted three healthy samples, rejected
a stall, and preserved a competing template selection made during the
last sample. A stale selector approval failed before SSH.

The accepted selection prepared a writable image matching the earlier
offline promotion byte for byte. Two x86-64 TCG cold boots from those
bytes selected the candidate and returned fresh verified first-frame
receipts. The retained signed disk and the prepared input kept their
digests.

The tested tools, input pins, SSH transcript, selector states and QEMU
logs are in `~/.local/state/vinix/section18-health-selection.S2FTYm`.
The verified sibling inventory has SHA-256
`85c89c4ffb3092f412acb303c98ec9fc23315f0311c4fb35380cf0e28904bf96`.

### SSH-only readiness and health qualification

Revision `31a1f4b0c` passed four native V test files and the loopback
OpenSSH runner with the retained signed x86-64 cache and first-frame
receipts from `section18-installed-health.f8DEBY`. The standalone command
retried one pending result with the same challenge, verified the receipt,
and collected three fresh responsive samples from the verified boot.

The runner checked expiry, wrong challenge and slot, altered installed
measurement, the previous boot UUID, and a boot change before the first
health sample. An invalid release approval or host pin produced zero
remote readiness calls. The managed command also retried readiness over
the same loopback connection and published a confirmation for the exact
active ticket. The server supplied controlled replies over real OpenSSH.

The source patch, binaries, retained input pins and transcripts are in
`~/.local/state/vinix/section18-ssh-only-health.Th2vHo/proof`. The verified
`proof.inventory.json` beside it has SHA-256
`dc67a6b104316c765e9f915527071cd62d56c03d732bd218069680e716a74fb7`.

### Readiness-only SSH qualification

Revision `0be8cfdd1` passed six native V test files. The three system-update
files also passed with AddressSanitizer and UndefinedBehaviorSanitizer.
The loopback OpenSSH fixture served first-frame evidence from the retained
signed x86-64 QEMU installation. The command retried once with the same
challenge, matched the local receipt verifier byte for byte, and made zero
desktop health requests. Pending readiness expired at the requested deadline.
An altered installed measurement, an invalid approval and the wrong SSH key
each failed with empty standard output. The invalid approval and wrong key
produced no guest readiness invocation.

The existing observer, managed confirmation, firmware promotion and template
selection regressions passed in the same run. The signed cache, retained
first-frame and firmware inputs, compiled tools, source patch and SSH replays
matched `~/.local/state/vinix/section18-ready-only-ssh.HZR6a8.tar.gz`.
Its SHA-256 is `fe5397f166b9250bbeb4339a8dd3a845ac8cb65d9f05e7835c99e6fe1f710aa5`.

### Disk-only installed-slot SSH qualification

Revision `dd2fcf377` passed eight native V test files and all five
system-update files with AddressSanitizer and UndefinedBehaviorSanitizer.
The selector fixture passed on RAM-backed APFS after its in-place change
check failed on HFS+ scratch.

The real loopback OpenSSH server returned controlled receipts based on the
retained signed x86-64 QEMU installation. `check-installed-ssh` matched the
local verifier byte for byte with one pinned installed-receipt request. A
stale challenge, a different EFI partition, changed init measurement,
multiline output, and a nonzero remote exit each yielded empty standard
output. Invalid approval and host key checks stopped before any remote
invocation. Replacing the private cache directory while SSH was running
also withheld output. The existing readiness-only, health, and managed
trial cases passed in the same run.

The source patch, binaries, logs, and input pins are in
`~/.local/state/vinix/section18-installed-slot-ssh.VH31Hr/installed-slot-ssh.tar.gz`.
The archive and its fresh restoration matched the complete byte and
metadata inventory. Archive SHA-256 is
`be6d054f9e6c1109a0c19bb8716c23c3a237a817c4af2fed5f04cf1062923416`.

### Installed GPT UUID qualification

Revision `281306d08` passed eight native system-update and trial-boot test
files, plus five update files with AddressSanitizer and
UndefinedBehaviorSanitizer. The selector fixture passed on APFS scratch,
where its change checks can distinguish subsecond timestamp updates.

The production workstation tool passed the full loopback OpenSSH replay
using retained readiness from the signed x86-64 ext2 installation. A
read-only inspection of its checksum-verified disk corroborated the disk,
EFI partition and root partition UUIDs. Matching full-slot verification
preserved the successful JSON. Mismatched disk and root UUIDs produced
empty standard output. Invalid pins stopped before SSH. A slot mismatch
also stopped health sampling, left the requested firmware output absent,
and preserved the firmware template selector.

The source patch, tested binaries, native and OpenSSH logs, and disk and
release input pins are in
`~/.local/state/vinix/section18-installed-gpt-pins.kBJ2t9/installed-gpt-pins.tar.gz`.
The complete archive matched both the original and restored workspaces.
Its SHA-256 is `88ad6f0a7e163989a6a07cad8cebf562848fec2cfd024071e11d73a9eca01182`.
