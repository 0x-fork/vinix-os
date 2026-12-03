# Reviewed volume mapping

The guest builds the installed volume and account tools, boots a
disposable disk with a known MBR signature, and exercises the normal
`vinix-admin storage` commands. It creates read-only and writable mappings,
grows a mapping and removes a mapping. It checks occupied and reused slots,
stale geometry on a pinned descriptor, a changed boot identity, digest and
argument checks, the authentication audit, and denial for an ordinary account.
The host checks the backing disk's bytes.

```sh
v -path '@vlib|@vmodules|tests/hardware-platform' \
    run tests/storage-volumes/managed-map/run.v aarch64 KERNEL NEW_STATE_DIR
```

Use `x86_64` with an x86-64 kernel and the matching compiler. The kernel must
support the guarded volume ioctl introduced by revision `ac836fbe3`.
[Hardware-platform test setup](../../hardware-platform/README.md)

## Retained results

Revision `0870873cc` passed on AArch64 HVF and x86-64 TCG. The host
fingerprint and path tests passed with AddressSanitizer and
UndefinedBehaviorSanitizer. The freestanding C allocation audit passed on
both targets. The retained workspace contains the staged binaries, generated
C, source patch, kernel digests and serial logs.

The workspace is `~/.local/state/vinix/section18-reviewed-mapping`. The
verified adjacent `section18-reviewed-mapping.inventory.json` has SHA-256
`47e60297112207ad6de56eeb41e969613f53dfb465f307332c6b8ed835b3d35c`.

### Reviewed growth and removal

Revision `ac836fbe3` passed on AArch64 HVF and x86-64 TCG. The kernel builds
applied the storage change in isolated worktrees at `640d61ccd`. Both guests
preserved the backing disk byte for byte. The focused host suites passed
with AddressSanitizer and UndefinedBehaviorSanitizer. The volume lifetime
test ran 200 guarded growth and removal cycles with balanced references,
allocation counts and budget charges. The generated kernel checks confirmed
stack-only storage in the new ioctl functions. The kernel allocation scanner
reported identical results for the baseline and changed builds, including
161 existing allowlist mismatches. The unchanged AES-XTS oracle in the wider
host suite failed to compile with the installed V on both revisions.

The archive `volume-proof.tar.gz` is in
`~/.local/state/vinix/section18-reviewed-volume-lifecycle`. It contains the
source patch, both kernels and their generated C, guest workspaces, compiler
identities and test logs. The archive matched every retained source file,
path, type, mode and link target before the temporary worktrees were retired.
The archive SHA-256 is
`eb8f562c43d784d5d7cf891943f138da0dc10c7f33c6eeb8b2f4dd10ede592ae`.
The verified adjacent inventory receipt SHA-256 is
`33ee5f1039ba1915d26a75466f6b00dcd0d160afffa6ba499a7270c8dc500163`.

Revision `37426c596` updated the oracle for fallible AES cipher creation.
The full `tests/storage-volumes/host` runner then passed all three test
files with AddressSanitizer and UndefinedBehaviorSanitizer. The log and
staged sources are under `~/.local/state/vinix/section18-volume-host.pZvAdP`.
The `host.log` SHA-256 is
`41e583f436aacd8916f5530de8b3f60d3e466b15e26a26c3f6d0082cd4d10b00`.

### Block status JSON qualification

Revision `895721813` passed the two native administration test files and both
formatter cases under AddressSanitizer and UndefinedBehaviorSanitizer. The
production volume stager built the command for both architectures.

The full AArch64 and x86-64 QEMU fixtures checked the packaged admin alias
against the direct command, compared mapper geometry with the text status, and
verified that growing a mapping keeps its generation. UID 1000 could read a
device with appropriate permissions and got no JSON through a restricted path.
Both passed the original audit and unchanged-disk checks. The stock x86-64
guest passed the new assertions before reaching its 100-second deadline. Its
replay reused the byte-identical stage, with the standard directory permissions
and a longer deadline for the full scenario.

The physical M1 ran the checksum-verified AArch64 binary over pinned SSH as
UID 1000. Both ANS devices refused access with empty standard output. The
temporary test directory was removed.

The source patch, compiled tools, input pins, guest logs and physical SSH
readback matched the complete private archive
`~/.local/state/vinix/section18-block-status-json.pWwcNr.tar.gz`.
Its SHA-256 is `0fafc165cb2c805dd4cf829d715fe093cec0cec91afbd877311250f31577ab12`.

### Storage mapping journal qualification

Revision `3fc13f60a` passed seven native test files, two focused files with
AddressSanitizer and UndefinedBehaviorSanitizer, and all 21 manual-free journal
cases with heap tracking.

Both disposable guests passed with the pinned `e4fb8cbfc` kernels. AArch64
used the stock runner with the retained musl SDK. The x86-64 TCG replay used
the stock runner's newly built tool stage and linked the final guest fixture
with the account module path. Both guests preserved every byte of the backing
disk.

The guests matched all 16 authorized attempts against the private raw records
and the journal CLI. The export reported counts for all six outcome kinds.
Successful direct root changes, read-only reviews and denied UID 1000 requests
sent to the authorization socket emitted no structured outcome. The original
authentication log retained the actors and outcomes, and UID 1000 could not
read or export the system journal.

The verified archive contains the source patch, pinned kernels, staged tools,
build logs and both guest workspaces. It is
`~/.local/state/vinix/section18-storage-outcomes.vRL8CR.tar.gz` with SHA-256
`b8456b456eacecb52354e519479264a5ed99743a5d93ec7e6d69144ef98f916a`.

### Mapping review JSON qualification

Revision `90c8d3599` passed the two native administrator CLI test files,
the three native storage tests, and the two focused mapping and status test
files with AddressSanitizer and UndefinedBehaviorSanitizer.

Both production volume stages and the complete AArch64 HVF and x86-64 TCG
guest suites passed with the pinned `e4fb8cbfc` kernels. The installed admin
and direct tools produced byte-identical JSON. Create, grow, and remove
reviews matched the text fingerprints, and the existing apply commands
accepted the JSON fingerprints. The fixture checked the live geometry,
read-only mode, generation, and the removal target. UID 1000 could review
a readable disk and was denied after read access was removed. Invalid and
denied reviews kept standard output empty. The original authorization and
journal assertions passed, and both backing disks matched their initial bytes.

The complete retained guest workspaces, compiled tools, native logs, source
patch, and input pins are in
`~/.local/state/vinix/section18-storage-review-json.6mqcVa/storage-review-json.tar.gz`.
The durable archive passed a complete data and metadata comparison against
the retained source. Its SHA-256 is
`3d5335cc199e3264b28418f698211d79abb90bd7cfc76de7128f23f94437e1a1`.
