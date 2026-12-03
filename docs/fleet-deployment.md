# Review and deploy packages across Vinix hosts

Run `vinix-fleet` on a macOS or Linux administration workstation. It collects
separate Vinix package proposals for explicitly named hosts and applies
reviewed proposals individually or across one approved receipt. It uses the
package service's additions mode, which preserves unrelated installed
application roots. Use the existing single-host deployment commands to review
removals.
[Package policy and deployment](application-distribution.md#offline-and-organization-deployment)

Build the host tool from the Vinix checkout.

```sh
v -cc cc -path '@vlib|@vmodules|.|tools/accounts' -o /tmp/vinix-fleet tools/fleet
```

## Prepare the inventory and lock

Use an inventory with up to 64 hosts and exactly six tab-separated fields per
row. Blank lines and lines starting with `#` are allowed. Keep this inventory
under the administrator's control.

| Field | Value |
| --- | --- |
| Name | A distinct lowercase alias starting with a letter |
| Address | DNS name or IPv4 address |
| Port | SSH port from 1 through 65535 |
| Account | The named Vinix administrator login |
| Host key | The middle Base64 field of the server's `ssh-ed25519` public key |
| Lock path | Absolute path to the remote deployment lock using letters, digits, slash, dot, hyphen or underscore |

Obtain each host's public key and verify its SHA-256 fingerprint through a
trusted channel. Use distinct endpoints and server keys. Each connection uses
its pinned key, strict host-key checking,
and the normal SSH agent or default public-key identity files. The tool uses
a direct SSH connection with configuration files, forwarding, and cached
connections disabled. [OpenSSH client configuration](https://man.openbsd.org/ssh_config)

Generate a nonempty format-2 deployment lock for one architecture with
`vinix-package deployment-lock`. Stage the exact lock bytes at each selected
host's configured path using the organization's SFTP workflow. The tool passes
the local file's SHA-256 to Vinix during review, apply, and audit. Hosts with
a different copy fail the package service's digest check.
[Remote organization administration](remote-organization.md#remotely-administer-packages)

## Review and apply

Use `review` with up to eight explicit aliases in the requested order. Use
`review-all` to review every host in the inventory in ascending alias order.
The complete inventory must contain one to eight valid hosts for `review-all`.
Use explicit aliases to review batches from a larger inventory.

```sh
/tmp/vinix-fleet review inventory.tsv editor-lock.json nightly-review lab-one lab-two
/tmp/vinix-fleet review-all inventory.tsv editor-lock.json complete-review
/tmp/vinix-fleet inspect nightly-review
```

Both review commands save a new owner-only receipt directory after every
selected host has returned a valid proposal for the pinned lock. A failed
or refused host leaves the requested receipt directory absent. `inspect`
works offline and prints the receipt digest, lock digest, host pins and
complete package review for each host. Read the package actions, versions,
permissions and disk requirements in each proposal before applying it.

Pass the approved receipt digest from `inspect` and choose one reviewed host.
The current inventory entry must match the review. An address, port, login,
key or lock path change requires a new review. Use an interactive terminal for the
remote package client's normal administrator password prompt.

```sh
/tmp/vinix-fleet apply inventory.tsv nightly-review "$approved_receipt_sha256" lab-one
```

The remote package service verifies the original fingerprint against current
state, publisher trust, policy and the digest-pinned lock before making changes.
Each host has its own result. After an interrupted connection or an uncertain
result, audit that host before deciding whether another operation is needed.
The same receipt can be used for another reviewed host while its proposal
remains current.

### Check an approved proposal against live hosts

Use `check-review` before a rollout to recompute each reviewed host's additions
proposal over the same pinned read-only SSH connection.

```sh
/tmp/vinix-fleet check-review inventory.tsv nightly-review \
    "$approved_receipt_sha256" editor-lock.json
```

The command validates the receipt digest, local lock, locked package versions
in each approved proposal, and every reviewed inventory row before connecting.
It visits reviewed hosts in alias order, checking the remaining hosts after a
connection or validation failure.

Standard output is one format-1 JSON object containing `architecture`,
`review_sha256`, `lock_sha256`, and a `hosts` array. Each row has a `host` alias
and a `status` of `match`, `changed`, or `unavailable`. The comparison includes
the action fingerprint and complete proposal terms. Current free space and
the cache-dependent size estimate are evaluated separately in `space`.
Its fields are `needed_bytes`, `available_bytes`, `reserve_bytes`, and
`sufficient`. A proposal that requires no writes reports sufficient space
even when free space has fallen below the reserve. Only verified replies
include a space sample. The command writes unavailable host errors to
standard error.

Exit status 0 means all proposals matched and had sufficient space. Status
3 means a proposal changed or a host had insufficient space. Status 1 takes
precedence if any host was unavailable. A failed local preflight returns 1
before writing any JSON. Each apply still verifies the approved fingerprint
against the host's current package state.

### Export shareable live preflight counts

`export-review-check` takes the same arguments and checks the same approved
hosts over pinned SSH.

```sh
/tmp/vinix-fleet export-review-check inventory.tsv nightly-review \
    "$approved_receipt_sha256" editor-lock.json
```

The format-1 JSON result contains `hosts`, the number of reviewed hosts,
and four counts. `ready` counts verified matching proposals with sufficient
space. `changed` counts verified proposals that differ from the approved
review. `insufficient_space` counts verified replies that fail the fresh
space check. `unavailable` counts hosts that did not return a verifiable
reply. A host can count as both changed and short of space. All four counts
include zero values.

The report omits architecture, host and package identifiers, approval
digests and exact disk figures. The command reports remote failures through
the unavailable count.
It uses the same exit statuses as `check-review`. Local validation failure
returns 1 before SSH or any JSON output. Use `check-review` for per-host
details.

### Compare two fleet proposals

Pass each proposal's receipt digest from `inspect` and the original deployment
lock. `compare-reviews` runs offline and verifies the saved proposals cover
the same architecture, lock, requested roots and complete pinned host rows.
Every locked package must have its expected version in each proposal. Host
selection order may differ between the captures.

```sh
/tmp/vinix-fleet compare-reviews previous-review "$previous_receipt_sha256" \
    current-review "$current_receipt_sha256" editor-lock.json
```

The version 1 JSON shows each host's recorded generation and review
fingerprint on both sides. Its `changes` list compares package actions, target
and installed versions, and target and installed permission declarations.
Permission order is ignored. The `installed_permissions_known` flag records
whether the proposal included the active permission declarations. Host and
package rows are ordered by alias and package ID.

`added` and `omitted` mean a row appeared or disappeared between proposals.
The JSON includes only the available side for those rows. `changed` includes
both versions of a row whose compared fields differ. Exit status 0 means the
compared rows are equivalent, 3 means at least one differs, and 1 means
verification failed. A failed verification emits no comparison. Use `inspect`
to read the complete proposals.

### Export shareable proposal change counts

Use the same receipts, approval digests and deployment lock with
`export-review-changes`.

```sh
/tmp/vinix-fleet export-review-changes previous-review "$previous_receipt_sha256" \
    current-review "$current_receipt_sha256" editor-lock.json
```

The format-1 JSON object gives the number of verified `hosts` and `added`,
`omitted` and `changed` package rows across them. A package change on two
hosts counts twice. The format number and aggregate totals are the complete
report. Exit status 0 means equivalent package rows, 3 means some rows
differ, and 1 means the verification failed before writing any JSON.

### Apply the full reviewed set

Use `apply-all` to apply the proposals for every host in one approved receipt.
The command verifies the receipt digest and every reviewed inventory entry
before opening an SSH connection. It visits up to eight reviewed hosts in
ascending alias order. Each connection uses that host's pinned SSH key and
asks for its own Vinix administrator approval in the terminal.

```sh
/tmp/vinix-fleet apply-all inventory.tsv nightly-review "$approved_receipt_sha256"
```

The rollout stops when a host's apply result cannot be confirmed. The summary
lists every reviewed alias as `confirmed`, `unconfirmed`, or `skipped`.
Exit status 0 means every host confirmed. Exit status 1 indicates a failed
local validation check or an unconfirmed apply. Confirmed hosts keep their
additions if a later host fails. Audit the attempted hosts after an
interruption and review the current state before issuing another rollout.

Use `--preflight LOCK` to check all hosts in the same interactive command
before starting a rollout.

```sh
/tmp/vinix-fleet apply-all inventory.tsv nightly-review "$approved_receipt_sha256" \
    --preflight editor-lock.json
```

The command verifies the approved receipt, deployment lock and pinned host
rows before connecting. It prints every host's live proposal and disk-budget
result in alias order. An unavailable host returns status 1. A changed
proposal or insufficient disk space returns status 3 when all hosts could
be checked. Either result withholds the rollout and lists every reviewed
host as skipped. Successful checks lead to the usual interactive approvals
and per-host fingerprint revalidation. If a later apply fails, the existing
rollout summary identifies confirmed, unconfirmed and skipped hosts.

### Save interactive rollout checkpoints

Add `--save-result NEW_RESULT_FILE` to keep a private, mode `0600` JSON Lines
record alongside the existing terminal output. Supply a new file in an
existing writable directory. Fleet creates the file exclusively and saves
the first checkpoint before the first SSH connection.

```sh
/tmp/vinix-fleet apply-all inventory.tsv nightly-review "$approved_receipt_sha256" \
    --preflight editor-lock.json --save-result nightly-rollout.jsonl
```

Each line is a complete format-1 snapshot. `review_sha256` identifies the
approved receipt and `hosts` lists each alias and its status in rollout
order. An alias starts as `skipped`, becomes `unconfirmed` before its SSH
apply starts, and becomes `confirmed` after the client reports success.
`preflight` is `not_requested`, `checking`, `blocked`, or `passed`. A blocked
preflight leaves all aliases skipped. The terminal checkpoint adds
`exit_status` with the same status as the command.

After an interruption, ignore any incomplete trailing line and use the last
newline-terminated record. An `unconfirmed` alias may have reached this
state before its SSH connection opened. Audit it before retrying. A
checkpoint write or flush failure stops the rollout before a further apply
and returns status 1. The file contains the receipt digest, host aliases
and outcomes. Each apply still prompts for Vinix administrator approval in
the terminal.

#### Inspect a saved rollout offline

```sh
/tmp/vinix-fleet inspect-result nightly-rollout.jsonl nightly-review "$approved_receipt_sha256"
```

Pass the approved review directory and the SHA-256 recorded at approval.
Fleet verifies that digest before reading the result, then checks every
complete checkpoint against the receipt and the rollout's ascending alias
order. It reads a caller-owned regular file of up to 32 KiB with no group
or other access and uses the file length observed at inspection.

The command prints the last complete validated JSON line. After an
interruption it skips an incomplete trailing line and returns the prior
checkpoint. A missing `exit_status` means the checkpoint records an unfinished
run. A successful inspection exits 0 even when the rollout's saved exit
status indicates a refusal or failure. Invalid completed JSON, impossible
transitions, and a mismatch with the approved receipt exit 1 with empty
standard output.

Inspection runs offline and checks the saved local account of the rollout.
Use [checkpoint recovery](#audit-the-unconfirmed-host-from-a-saved-rollout)
to check the current package state on an unconfirmed host.

#### Export rollout counts offline

```sh
/tmp/vinix-fleet export-result nightly-rollout.jsonl nightly-review "$approved_receipt_sha256"
```

The export applies the same private-file and approved-review checks as
`inspect-result`. It prints one format-1 JSON object with `hosts`,
`confirmed`, `unconfirmed`, `skipped`, and `outcome`. The three counts add up
to `hosts` in the last complete checkpoint. An `outcome` of `complete`
means all hosts were confirmed. `failed` covers a withheld rollout or an
unconfirmed apply with a terminal status. `unfinished` means the latest
checkpoint lacks a terminal status, as it does during a run or after an
interruption. The report contains no aliases, addresses, filenames, hashes,
preflight results or recorded exit codes.

The command runs offline and exits 0 for any valid checkpoint. Rejected
inputs exit 1 and leave standard output empty.

#### Compare two saved rollouts offline

```sh
/tmp/vinix-fleet compare-results previous-rollout.jsonl current-rollout.jsonl \
    nightly-review "$approved_receipt_sha256"
```

Both journals must belong to the same approved review and match its host
list. Fleet checks every completed checkpoint and compares the last valid
record in each journal. An incomplete trailing line is ignored. The
comparison uses the order of the two file arguments.

The format-1 JSON report includes `review_sha256`, `previous`, `current`,
and `changes`. Each attempt reports its `preflight` and `outcome`. A
completed or failed attempt includes its saved `exit_status`. An unfinished
attempt omits that field. Each changed host has its alias and its `previous`
and `current` statuses, sorted by alias. An empty `changes` list can still
accompany a change in the overall attempt state. Keep the report private.

The comparison runs offline. It exits 0 for any valid pair and exits 1
with empty standard output for an unapproved review, a mismatched host list
or an invalid journal.

#### Export rollout transition counts offline

```sh
/tmp/vinix-fleet export-result-changes previous-rollout.jsonl current-rollout.jsonl \
    nightly-review "$approved_receipt_sha256"
```

Like `compare-results`, the export validates every complete checkpoint in
both journals against the approved review. The format-1 JSON reports `hosts`,
`previous_outcome`, and `current_outcome`. Each outcome is `complete`,
`failed`, or `unfinished`. The `unchanged` count and six directional counts
add up to `hosts`. The directional fields are `skipped_to_unconfirmed`,
`skipped_to_confirmed`, `unconfirmed_to_skipped`, `unconfirmed_to_confirmed`,
`confirmed_to_skipped`, and `confirmed_to_unconfirmed`. Counts of zero are
included. Reversing the input files reverses the directions and swaps the
outcomes. Two attempts can have different outcomes while every host's
status remains the same.

Standard output contains only the schema version, outcomes and counts. The
command exits 0 for any valid pair. Rejected inputs exit 1 with empty
standard output, and diagnostics go to standard error. The command runs
entirely offline.

#### Audit the unconfirmed host from a saved rollout

```sh
/tmp/vinix-fleet audit-result inventory.tsv nightly-rollout.jsonl nightly-review \
    "$approved_receipt_sha256" editor-lock.json
```

The command validates the complete saved history against the approved review
and checks the local deployment lock. It uses the latest complete checkpoint
to select at most one unconfirmed host. The host's current inventory entry
must match the SSH endpoint and host key in the approved review, and the
remote audit must cover every package in the locked closure.

The versioned JSON report contains `format`, `status`, `host`, and the
package `audit`. `match` exits 0 and `drift` exits 3. A valid checkpoint
with no unconfirmed host returns only `format` and `status` with value
`no_unconfirmed`, exits 0, and makes no SSH connection. Invalid inputs and
unavailable or incomplete audits exit 1 with empty standard output.

The command reads live installed metadata over pinned SSH and leaves the
checkpoint and the installation untouched. An unfinished checkpoint can
come from a rollout still in progress. The audit describes package state
when queried. An interactive apply uses the approved review fingerprint
and requires administrator approval.

#### Export shareable checkpoint audit counts

```sh
/tmp/vinix-fleet export-result-audit inventory.tsv nightly-rollout.jsonl nightly-review \
    "$approved_receipt_sha256" editor-lock.json
```

The export uses the same saved history, approval, local lock, pinned SSH
connection, and complete package coverage checks as `audit-result`. The JSON
output contains `format` and `status` alongside `matching_rows`, `missing_rows`,
and `changed_rows` for the selected host's locked closure. It omits host and
package identities, paths, keys, versions, and digests. Share only standard
output.

`match` exits 0 and `drift` exits 3. A valid result with no unconfirmed host
returns `{"format":1,"status":"no_unconfirmed"}` locally and exits 0. A
rejected input, unavailable host, or incomplete audit exits 1 with empty
standard output.

#### Prepare a fresh review for the remaining hosts

Use `review-remaining` after an interrupted or failed rollout to review the
hosts marked `skipped` or `unconfirmed` in its last complete checkpoint.

```sh
/tmp/vinix-fleet review-remaining inventory.tsv nightly-rollout.jsonl nightly-review \
    "$approved_receipt_sha256" editor-lock.json recovery-review
/tmp/vinix-fleet inspect recovery-review
```

Fleet validates the saved history, approval digest, and local deployment
lock before contacting any hosts. It verifies the selected inventory entries
against the prior review and requests a fresh proposal in ascending alias
order. Each proposal must cover the full locked package set. Fleet saves a
new private receipt only after all selected hosts return valid proposals.
For a completed rollout, Fleet reports locally that all hosts finished.

An unconfirmed host may already have installed some or all of the approved
packages. The new proposal reflects its state when queried. Inspect and
approve the new receipt and digest before applying it through the usual
administrator prompt. Keep the original receipt and checkpoint as the record
of the prior rollout.

#### Verify the recovery review offline

After inspecting the recovery review, use both recorded receipt digests to
verify its scope against the latest complete checkpoint before applying it.

```sh
/tmp/vinix-fleet verify-recovery-review nightly-rollout.jsonl nightly-review \
    "$approved_receipt_sha256" recovery-review "$recovery_receipt_sha256" editor-lock.json
```

The recovery review must cover exactly the `unconfirmed` and `skipped`
hosts, with the original pinned SSH endpoints, keys, accounts and remote
lock paths. Fleet verifies both receipt digests, the saved checkpoint history
and the local deployment lock. Both reviews must use the same architecture,
lock digest and requested roots, and every proposal must include the locked
package versions. A host's new proposal can reflect changes since the
original review.

On success the command exits 0 and prints one format-1 JSON object with
`original_review_sha256`, `recovery_review_sha256` and `hosts`. Each host
has its alias and its prior checkpoint `status`, in ascending alias order.
A completed rollout or rejected input exits 1 with empty standard output.
Verification runs entirely offline. Use `check-review` or
`apply-all --preflight LOCK` to compare the recovery proposal with live state.

#### Export recovery review counts offline

```sh
/tmp/vinix-fleet export-recovery-review nightly-rollout.jsonl nightly-review \
    "$approved_receipt_sha256" recovery-review "$recovery_receipt_sha256" editor-lock.json
```

The export verifies the same two approvals, private checkpoint history,
host pins and deployment lock as `verify-recovery-review`. It prints one
format-1 JSON object with `rollout_outcome` (`failed` or `unfinished`),
`confirmed`, `remaining`, `unconfirmed`, `skipped`, and `packages_per_host`.
`confirmed` counts hosts already confirmed in the original checkpoint.
`remaining` is the sum of `unconfirmed` and `skipped`, and `packages_per_host`
counts the locked package versions verified in each remaining host's review.
The JSON contains no host or package identities, paths, or digests.

A valid recovery review exits 0. A completed rollout or rejected input exits
1 with empty standard output and a generic diagnostic. Use the detailed
verifier to investigate a refusal locally.

### Check coverage

```sh
/tmp/vinix-fleet audit inventory.tsv nightly-review "$approved_receipt_sha256" lab-one lab-two
```

Audit reports metadata coverage per host and keeps checking the other named
hosts if one is unavailable. Exit status 0 means all selected hosts match,
3 means at least one differs, and 1 means a request failed or an audit was
unavailable. Audit checks installed metadata. Use the package service's health
command to verify payload integrity.

### Check every reviewed host as JSON

```sh
/tmp/vinix-fleet audit-all inventory.tsv nightly-review "$approved_receipt_sha256" editor-lock.json
```

`audit-all` checks the approved review digest, the local deployment lock and
every reviewed inventory row before it connects. It visits only the reviewed
hosts in alias order. Each reply must cover the complete locked package set,
including dependencies. The command keeps checking after a failed request
or incomplete reply.

Standard output is one format-1 JSON object with `architecture`,
`review_sha256`, `lock_sha256` and a `hosts` array. Each entry contains a
`host` alias and its `status`, which is `match`, `drift` or `unavailable`.
The command reports individual request errors on standard error. Exit status
0 means every host matched, 3 means all reports were verified and at least
one host differed, and 1 means a report was unavailable or input validation
failed. An input validation error stops the command before it emits JSON.

### Export host counts from a live audit

```sh
/tmp/vinix-fleet export-audit-all inventory.tsv nightly-review "$approved_receipt_sha256" editor-lock.json
```

`export-audit-all` runs the same verified checks over the reviewed hosts.
Its format-1 JSON contains `status`, `matching_hosts`, `drifting_hosts`, and
`unavailable_hosts`. Each host contributes to one count. An unavailable
report takes precedence over drift for the overall status and exit code.
`match` exits 0, `drift` exits 3, and `unavailable` exits 1. Invalid input
exits 1 before any SSH request and leaves standard output empty.

Standard output omits host aliases, addresses, architecture, hashes, and
package details. Standard error may describe invalid local input. Once the
audit starts, the export reports host failures there with a single generic
message. Use `audit-all` to see which hosts failed and why.

### Save package coverage for later inspection

Keep the exact deployment lock used for review. `audit-save` verifies the
approved review digest, the selected inventory rows, and the local lock bytes
before contacting SSH. It checks that each host returns one row per locked
package with the expected version, including dependencies. A complete result
is saved to a new private directory even when it records drift. An unavailable
host or incomplete report prevents publication.

```sh
/tmp/vinix-fleet audit-save inventory.tsv nightly-review "$approved_receipt_sha256" \
    editor-lock.json nightly-coverage lab-one lab-two
/tmp/vinix-fleet inspect-audit nightly-coverage editor-lock.json "$audit_sha256"
```

Use `audit-save-all` after a rollout to save coverage for the whole approved
review. It checks every reviewed host against the current inventory before
connecting, then visits those hosts in ascending alias order. Additional hosts
in the inventory are outside the review. A missing or changed reviewed entry
stops the command before the first connection.

```sh
/tmp/vinix-fleet audit-save-all inventory.tsv nightly-review "$approved_receipt_sha256" \
    editor-lock.json nightly-full-coverage
```

Save `audit_sha256` from the coverage command alongside the reviewed digest.
`inspect-audit` works offline. It checks the lock and every row again, then
prints the audit and review digests, the pinned hosts, and their complete
reports. Supply the saved audit digest to detect edits. The optional digest
can be omitted to see the digest of a structurally valid record.

These commands return 0 for a complete match, 3 for complete coverage with
drift, and 1 on failure. The recorded generations and package rows describe
installed metadata at the time each host was checked.

### Verify coverage against the approved review offline

Keep the approved fleet review and its SHA-256 alongside the saved audit and
its SHA-256. `verify-audit` uses both digests and the original deployment
lock to verify that the audit covered every host and package in that review.

```sh
/tmp/vinix-fleet verify-audit nightly-full-coverage "$audit_sha256" \
    nightly-review "$approved_receipt_sha256" editor-lock.json
```

The command checks the architecture, lock, embedded review digest and all
pinned host fields. It also verifies the locked package rows and versions in
every proposal and audit report. A valid audit for a subset of reviewed
hosts fails verification. No SSH connection or inventory file is required.

Standard output is one format-1 JSON object with `architecture`,
`audit_sha256`, `review_sha256`, `lock_sha256`, and a `hosts` array ordered by
alias. Each host has its recorded `match` or `drift` status. Exit status 0
means every verified host matched, 3 means verified coverage contains drift,
and 1 means verification failed and no JSON was written. Use `inspect-audit`
to read the saved package rows. The results describe the saved reports at
the time of collection.

### Export shareable coverage counts offline

```sh
/tmp/vinix-fleet export-audit nightly-full-coverage "$audit_sha256" \
    nightly-review "$approved_receipt_sha256" editor-lock.json
```

`export-audit` runs the same digest, review, lock, host, and package checks
as `verify-audit`. It requires complete coverage of the approved fleet
review and runs without an SSH connection. Standard output contains only
a format-1 JSON object with `matching_hosts`, `drifting_hosts`,
`matching_rows`, `drifting_rows`, and `drift_fields`.

Each row represents one locked package on one host. `drift_fields` lists
how many rows reported each of the fixed metadata differences
`architecture`, `metadata_sha256`, `public_key`, `repository`, `requested`,
`sequence`, and `version`, including zero counts. A row can increment
several field counts. A missing package increments `drifting_rows` without
incrementing any field count. The export omits host and package identities,
paths, and the original metadata values.

Exit status 0 means every verified host matched, 3 means verified coverage
contains drift, and 1 means verification failed without writing JSON.

### Compare two saved coverage reports

Pass the two audit digests recorded when saving coverage and the original
deployment lock. `compare-audit` runs offline. It requires both reports to
cover the same architecture, lock, approved fleet review and complete set of
pinned host entries. Host selection order may differ between the two captures.

```sh
/tmp/vinix-fleet compare-audit previous-coverage "$previous_audit_sha256" \
    current-coverage "$current_audit_sha256" editor-lock.json
```

The command prints version 1 JSON ordered by host alias and package ID. Each
host reports both recorded generations, both coverage results, and the changed
package rows. `resolved` means a drifted row now matches, `introduced` means a
matching row now differs, and `changed` means a remaining drift record differs.
Each change includes the expected version, recorded installed versions and
metadata fields that differed from the lock. A host with unchanged package rows has
an empty `changes` array. Exit status 0 means the current report matches on
every host, 3 means the current report contains drift, and 1 means verification
failed. Verification failure produces no comparison on stdout.

### Export shareable drift changes offline

Pass both audit digests, the reviewed deployment receipt and its digest,
and the original deployment lock.

```sh
/tmp/vinix-fleet export-audit-changes previous-coverage "$previous_audit_sha256" \
    current-coverage "$current_audit_sha256" reviewed-deployment \
    "$approved_receipt_sha256" editor-lock.json
```

Both saved audits must cover every locked package on every pinned host in
the approved review. The command verifies the review and lock once and
checks both audits against them offline. The format-1 JSON object contains
`introduced`, `resolved`, and `changed` totals across all reviewed hosts.
The counts use the same per-package change definitions as `compare-audit`.
An unchanged drift row adds zero to these counts. Exit status 0 means the
current report matches on every host, 3 means the current report contains
drift, and 1 means verification failed before writing JSON.

## Verification

The local fixture drives the compiled fleet command with a controlled SSH
stand-in and a real pseudo-terminal for apply. It checks host pins and every
remote argument, and runs the installed OpenSSH client in `-G` mode to evaluate
the generated options without connecting. It covers wrong review modes,
invalid inventory entries, atomic publication after all reviews, changed pins,
receipt mismatch, apply refusal outside a terminal, lost completion, and
per-host audit results. The saved audit checks also cover omitted dependencies,
wrong expected versions, tampered records, and refusal to publish after a later
host fails. Full coverage checks verify reviewed aliases in order, refusal of a
missing or changed reviewed inventory entry before SSH, all package rows, and
publication for both complete match and drift outcomes. Rollout checks cover
alias ordering, terminal approval, receipt and inventory preflight, an
unreviewed inventory entry and stop on the first unconfirmed host. Proposal
comparison and count export checks use a path without SSH and verify exact
approval, package changes and deterministic output. Offline audit verification
also checks both approval digests, the complete reviewed host set, pinned
host fields and locked package coverage on both sides.

```sh
v -cc cc -path '@vlib|@vmodules|.' -o /tmp/fleet-fixture tests/fleet/run.c.v
/tmp/fleet-fixture /tmp/vinix-fleet /path/to/new-fixture-state
```

The macOS fixture passed with the fleet changes applied to `021832359`.
The host tool also linked as a static x86-64 Linux executable. The retained
workspace `~/.local/state/vinix/section18-fleet-qualified` contains the
tested source patch, binaries, command log and compiler output. Its verified
adjacent inventory SHA-256 is
`531c020e1b56e294ddf0f75b022bdd82e95304dbd79ae75fc5c9d77883d82e72`.

### Packaged OpenSSH in QEMU

The guest fixture boots two disposable targets on one hypervisor, each with
its own package state, Ed25519 host key, and loopback-only SSH endpoint. The
host uses its OpenSSH client and an isolated agent holding a temporary login
key. The guests run the packaged OpenSSH and PAM stack and the production
account, package, and authentication tools.

```sh
v -cc cc -path '@vlib|@vmodules|.|tools/accounts|tests/hardware-platform' \
    -o /tmp/vinix-fleet-guest tests/fleet/guest-qualification
/tmp/vinix-fleet-guest aarch64 /path/to/kernel /path/to/network-root \
    /tmp/vinix-fleet /path/to/new-state 23481 23482
```

Use an architecture-matched packaged network root containing BusyBox, the
musl loader, the PAM-enabled OpenSSH server and its session binary, and the
Vinix SSH PAM configuration and modules. The guest toolchain and QEMU
inputs follow the hardware test configuration. Choose two unused unprivileged
TCP ports. [Hardware test setup](../tests/hardware-platform/README.md) · [Packaged SSH fixture](../tests/network/README.md)

The fixture generates a signed local repository and installs an unrelated
baseline package on both guests. It creates a format-2 lock with `vinix-package`
on the first guest and uses SFTP to stage the exact bytes on both. It checks that
a substituted SSH pin, a wrong administrator password and changed staged lock
bytes each fail. It compares individual audit results before and after applying
the reviews through a host PTY. Each guest verifies the installed payloads, the
preserved baseline package, and the privileged action's audit attribution.

Revision `32cf2c956` passed with two AArch64 HVF guests and two x86-64 TCG
guests under QEMU 11.1.3. The first authorized apply produced one matched host
and one drifted host. The second produced two matches. The local stand-in
fixture also passed. The QEMU tests used local repositories and one
hypervisor. Production network and fleet rollout remain open.

The workspaces, source patch, build and serial logs, and kernel hashes are
retained under `~/.local/state/vinix/section18-fleet-guest-final`. Both
compressed workspace archives matched their complete input trees. The verified
adjacent `.inventory.json` has SHA-256
`cbf24546e43e1c88d0c7aea9d208048a4d6e598ecf9eaeccdf5598861c480aca`.

### Saved fleet coverage verification

Revision `80bdeeae5` passed with two AArch64 HVF guests and two x86-64 TCG
guests under QEMU 11.1.3. Each run saved and inspected coverage before apply,
after applying to one host, and after applying to both. Every report covered
the requested package and its locked dependency. A changed lock on the second
host prevented publication after the first host replied. Each guest verified
the installed dependency and the unrelated baseline package.

The stand-in fixture passed the local lock, omission, version, overwrite,
and digest checks. Three native SSH-directory test files passed, and the
fleet CLI linked as a static Linux executable for both architectures.

The source patch, binaries, guest logs, and saved reports are retained in
`~/.local/state/vinix/section18-fleet-audit.Tf7fVa`. Its verified sibling
`.inventory.json` has SHA-256
`396b8262188a55f24f349ada1bc09623f859717f591ab1853aba1f55c25c6b8c`.

### Offline audit comparison verification

Revision `abb9f01b2` compared the saved AArch64 and x86-64 OpenSSH audits
with SSH unavailable. Comparison after the first apply reported that both
locked packages on the first host now matched and returned 3. Comparison
after the second apply resolved both rows on the second host and returned 0.
Comparing the final capture to the baseline reported all four missing rows as
introduced drift. Each comparison preserved the recorded generations.

The local fixture checked deterministic host ordering, unchanged drift,
metadata-only changes, and refusal of missing or stale audit pins, changed
review or lock digests, a changed host key, a different host set and an
omitted dependency. The CLI linked as a static Linux binary for both
architectures.

The build logs, source patch, input receipts and replay results are retained
in `~/.local/state/vinix/section18-fleet-compare.NFVgb4`. Its verified sibling
`.inventory.json` has SHA-256
`010adfdc15b4613a85d50ada01864e62b2769a8e28d8fb467090526a369c20f5`.

### Ordered rollout verification

Revision `6d54d381c` passed a local PTY fixture and two packaged OpenSSH
rollouts under QEMU 11.1.3, one on AArch64 HVF and one on x86-64 TCG. A
rejected first password left the second guest skipped. A changed deployment
lock on the second guest stopped a later rollout after the first guest
confirmed. The audit then showed one match and one missing deployment. After
restoring the lock and approving a new review, both guests confirmed. Each
guest verified the requested package, its locked dependency, the unrelated
baseline package and the administrator audit for UID 1000.

The local fixture also checked ordering with reversed receipt and inventory
rows, an additional unreviewed alias, and refusal of a missing or changed
later inventory entry before the first SSH call. The CLI linked statically
for both Linux architectures. The guest pairs used loopback on one
hypervisor. Physical fleet qualification remains open.

The source patch, binaries, command transcripts and guest workspaces are
retained in `~/.local/state/vinix/section18-fleet-rollout.vjqwDl`. Its
verified sibling `.inventory.json` has SHA-256
`19f38ee43db5356645b93d2746fc8d593543da5a527daaa48b8f6f198b332cee`.

### Offline proposal comparison verification

Revision `8a0ae66c5` compared the before and retry receipts from both packaged
OpenSSH rollout captures with SSH absent from the executable path. Each replay
reported that the first host's two locked packages changed from install to keep.
It preserved both recorded generations and the second host's empty changes.
Comparison with the same retry receipt returned 0 on each architecture.

The native fixture covered action, installed version and permission changes,
added and omitted rows, stable ordering, and refusal of a stale receipt pin,
different host pins, different lock bytes, or incomplete locked package coverage.
Both AArch64 and x86-64 Linux executables linked statically.

The source patch, binaries, input receipts and output are retained in
`~/.local/state/vinix/section18-fleet-review-diff.UdMIQo`. Its verified sibling
`.inventory.json` has SHA-256
`3abfdf8a2ea58ba23eec78e9bd75097d25dc58221eead18ae8f54be27df9a9e6`.

### Offline count-only proposal comparison qualification

Revision `d8fb9f07c` passed the native fleet pseudo-terminal and SSH stand-in
fixture. The count export returned two hosts, one added row, one omitted row
and two changed rows. Both proposal commands refused bad receipt digests,
modified lock bytes, changed host pins, a different host set, and incomplete
locked package coverage before emitting JSON. The fleet command passed the
fixture under AddressSanitizer and UndefinedBehaviorSanitizer. Symbolization
was disabled for the empty executable path. Both Linux architectures linked
statically.

An offline replay of the retained packaged OpenSSH proposals from each guest
architecture counted two hosts and two changed rows. Comparing identical
proposals produced zero changes. Each detailed comparison matched the
recorded output byte for byte.

The tested source patch, binaries, captured inputs and results matched the
complete private archive
`~/.local/state/vinix/section18-fleet-review-counts.O6PD22.tar.gz`.
Its SHA-256 is `5a37aaaefac57b976c06978b1378aee17f7720e5a9f90324c844f8ce0b948f89`.

### Full reviewed coverage qualification

Revision `132195067` passed the local fixture and two-target packaged OpenSSH
suites on AArch64 HVF and x86-64 TCG. Reversed receipt and inventory rows still
produced coverage in alias order. Both guest runs saved both hosts and both
locked packages before the rollout, after the first apply, and after the final
apply, with exit statuses 3, 3, and 0. A changed lock on the second guest
returned 1 before publication. The local fixture also refused missing and
changed reviewed inventory rows before opening SSH and ignored an unreviewed
alias. The fleet CLI linked statically for both Linux architectures.

The x86-64 fixture directed Limine's archive extraction to private RAM after
the host temporary filesystem ran out of space. The proof includes the
one-line scratch path change, commands, source patch, guest and host logs,
review and coverage records, and the matching original and restored typed
inventories. It is retained at `~/.local/state/vinix/section18-fleet-full-audit.pvMBIX`.
The verified sibling `.inventory.json` has SHA-256
`052179ee8908239f356892ffe7e359eaeabc1bf7b3ce3128466205945d3bfb1c`.
The complete guest archives are retained in
`~/.local/state/vinix/section18-fleet-archive-retention.99L1Wf`. Their SHA-256
values match the original RAM copies. Restoring each retained archive matched
all 274 typed entries, including permissions and symbolic-link targets.
The verified sibling `.inventory.json` has SHA-256
`9bd36efd049fe4bfcb3a032e0eaed876f6d0efe84a8ea244ffecebde527b1e2e`.

### Full fleet JSON audit qualification

Revision `6051e92ef` passed the native fleet and deployment-audit protocol
fixtures. The fleet fixture checked the exact JSON, alias order, refusal of
changed local inputs before SSH, and exclusion of an unreviewed alias. It
also checked that invalid dependency coverage and failed requests yield
`unavailable` while the command continues checking the other hosts.

The packaged OpenSSH guest pairs passed on AArch64 HVF and x86-64 TCG. Each
run observed drift on both hosts, kept one host's drift when the other host's
lock changed, and verified a mixed result and a complete match after the
reviewed rollout. Both Linux workstation binaries linked statically.

The source patch, pinned inputs, guest workspaces, binaries and logs are in
`~/.local/state/vinix/section18-fleet-audit-all.mVRd6w`. The verified sibling
`.inventory.json` has SHA-256
`510f0008af361d3a7cb7cd0488c5121752514c6acecb6c13b98e36f228a363ed`.

### Offline full audit verification qualification

Revision `894b9617f` passed the native fleet PTY and SSH stand-in fixture and
the deployment audit protocol tests. The fleet fixture checked missing and
stale audit and review digests, changes to the lock and host pins, and an
omitted dependency in either the saved proposal or audit. Both Linux
workstation binaries linked statically.

With SSH absent from the executable path, `verify-audit` replayed the three
original coverage captures from the two AArch64 HVF guests and the two
x86-64 TCG guests. The respective captures showed two drifted hosts, one
matching host, and two matching hosts. The command returned 3, 3, and 0 on
both architectures. Existing inventory verification checked the retained
inputs before replay. On each architecture, `inspect-audit` accepted a
one-host subset as saved data. `verify-audit` refused that subset and also
refused a separate valid retry review, both with exit status 1 and no JSON.

The complete replay archive matched the retained input copies, executable
hashes, source patch and logs. It is
`~/.local/state/vinix/section18-fleet-verify-audit.2iOPDS.tar.gz` with SHA-256
`11ab26d87a6e751a2b4164b3870fd586ab3ed8c8a4519db5150fbf4ff3ecbe5a`.

### Offline count-only audit export qualification

Revision `5238d5da3` passed the native fleet PTY and SSH stand-in fixture and
the deployment audit protocol tests. The fixture checked exact JSON, including
overlapping metadata difference counts, as well as empty stdout after failed
digest, host, package, and review checks. AArch64 and x86-64 Linux workstation
binaries linked statically.

With SSH absent from the executable path, `export-audit` processed the original
AArch64 and x86-64 OpenSSH fleet captures restored from the verified archive
above. On each architecture, the three reports counted zero, one, and two
matching hosts and zero, two, and four matching package rows, respectively.
Only missing packages accounted for drift in these captures. Exit statuses
were 3, 3, and 0. The captured one-host subset and separate approved retry
review both returned 1 with empty stdout on each architecture.

The source patch, captured input bytes, binaries, and logs matched the private
archive `~/.local/state/vinix/section18-fleet-export-audit.3HHF6d.tar.gz`, with
SHA-256 `a689647f4946e696bef771f2d38906aa68b6f565a7785311bec16f1c75a24866`.

### Offline count-only audit comparison qualification

Revision `86156c717` passed the native fleet PTY and SSH stand-in fixture and
the deployment audit protocol tests. The fixture verified introduced,
resolved, changed and unchanged drift, and empty stdout on a bad pin,
incomplete locked package or review coverage, or a changed host row.
AArch64 and x86-64 Linux workstation builds linked statically.

With an empty executable path, the native CLI verified and compared the
archived OpenSSH audit series for both architectures. The first apply and
the remaining apply each resolved two package rows. Comparing the completed
rollout with the original audit introduced four rows. These runs returned
3, 0 and 3 respectively. Each architecture's one-host capture failed on
either side, and the separate retry review failed with the full captures.
All those failures returned 1 with empty stdout.

The private archive `~/.local/state/vinix/section18-fleet-audit-changes.1GhxG2.tar.gz`
contains the tested source patch, binaries, restored audit inputs and
results. Its complete inventory verified. Its SHA-256 is
`3864d317d8e61479a2c79a90c3844f96bb1418e06bff9c3d1b2ead65d6f1ec2f`.

### Full inventory review qualification

Revision `1bb28e71c` passed the native fleet and deployment audit protocol
fixtures. The native fleet fixture supplied the same proposals to both
commands and verified byte-identical receipts for `review-all` and explicit
alias-ordered `review`. It also checked read-only SSH arguments, refusal of
nine hosts before SSH, receipt publication after both replies, and selective
review of one alias from the larger inventory.

Two packaged OpenSSH guests passed on each of AArch64 HVF and x86-64 TCG
under QEMU 11.1.3. The complete runs took 110 and 249 seconds, respectively,
including guest tool builds and boot media assembly. The all-host and
explicit ordered reviews agreed on the receipt fields while the live
`disk_available` measurement could change between connections. Changing the
second guest's staged lock returned status 1 and left the receipt directory
absent. The existing selective review, rollout and package audit cases also
passed. The x86-64 boot build used APFS scratch for its sparse disk template.

The verified compact archive
`~/.local/state/vinix/section18-fleet-review-all.y2awP7TX.tar.gz` retains the
source patch, executable identities, inputs, logs and receipts. Its SHA-256
is `a2ef3d4290a797bf2e089a8462c184243bb7a03690b97d5123631c4c071e5857`.
The complete guest archives are in
`~/.local/state/vinix/section18-fleet-review-full.GZJH2A`. Both durable copies
passed byte and metadata verification against the retained workspaces. The
compact archive includes their original inventories and verification results.

| Complete archive | SHA-256 |
| --- | --- |
| `aarch64.tar.gz` | `ce13de7a4a5a7927caa4e1a4c05bd598b19b52313c2913300ac899f864f4234f` |
| `x86_64.tar.gz` | `1c9a37a8bd678df34d630494ebf7a055d2365d320bb3d2e317b7d992cf603f0b` |

### Live approval preflight qualification

Revision `d8040cdf0` passed the native fleet suite and all 27 package protocol
test files. The fleet fixture refused a wrong approval digest, changed lock,
changed or missing reviewed pin, and incomplete approved proposal before SSH.
It verified that live free space and the cache-dependent disk estimate can
change while the terms still match. Insufficient free space independently
produced exit status 3. A changed fingerprint or package row also produced
status 3. An unavailable result took precedence and the other host was
still checked.

Two pinned packaged OpenSSH guests passed on each architecture. The AArch64
suite took 80 seconds and the x86-64 suite took 192 seconds, including
guest tool builds and boot media assembly. Both checked matching proposals,
an unavailable result from the second host when its staged lock changed,
and the first host's stale approval after it applied during a partial rollout.
The initial fixture setup refused the group-writable mount root. Both runs
started after the private APFS volume root was set to mode `0700`.

The durable compact qualification archive is
`~/.local/state/vinix/section18-fleet-preflight.7XK539/qualification.tar.gz`
with SHA-256
`f9d6e06ee26a97ff24417293961892cada31355782ac3236eadbd0c9c3dbd1bc`.
It retains the source patch, executable identities, logs and receipt data.
The complete guest archives are in
`~/.local/state/vinix/section18-fleet-preflight.7XK539/full-guests`. Both
durable copies passed byte and metadata comparison against the retained
workspaces. The compact archive includes their original checksum and
inventory files.

| Complete archive | SHA-256 |
| --- | --- |
| `aarch64.tar.gz` | `5d3411e7eaf4295d0a9c43661cca52973d00274749781877969011d342aa9194` |
| `x86_64.tar.gz` | `c56078a944bc3dcb6070712191d7cf8845ac5fbdfcec94d520f2c3e121d1571a` |

### Checked rollout qualification

Revision `af2c18035` passed the native fleet PTY fixture and all 27 package
protocol test files. The fleet fixture verified local refusal before SSH
for a wrong approval digest, changed lock, and changed host pin. A stale
proposal, an unavailable host, or an insufficient fresh disk budget left
both hosts skipped. It also verified read-only checks in alias order before
the first apply and stop-on-first-unconfirmed reporting after preflight.

Two pinned packaged OpenSSH guests passed under QEMU 11.1.3 on each of
AArch64 HVF and x86-64 TCG. The runs took 77 and 197 seconds including
guest tool builds and boot media assembly. A changed lock on the second
guest withheld the rollout before either administrator prompt. The next
audit confirmed that the first guest still lacked the selected packages.
After a partial rollout, a stale approval withheld a checked retry. A
fresh approval then prompted each host in turn and confirmed both applies.

The durable compact archive with the tested source patch, executable
identities, inputs, logs and receipts is
`~/.local/state/vinix/section18-checked-rollout.tVW4AQ/qualification.tar.gz`.
Its SHA-256 is
`10a14e22a7a1f09a9ddd010254776d6251e87a0c6b5ff641c7d5f56293f0505d`.

The complete guest archives are in
`~/.local/state/vinix/section18-checked-rollout.tVW4AQ/full-guests`.
Both durable copies passed SHA-256 and complete byte and metadata
comparison against their original guest workspaces.

| Complete archive | SHA-256 |
| --- | --- |
| `aarch64.tar.gz` | `e4699910301d9ec812928c9526b1c8b95d3f3b1ae3b76af118547c7e6754db23` |
| `x86_64.tar.gz` | `1cc1ffc07d15899ebe1afeff3b5c9a8ee43408844353b7e5df3654f2fee3b6c4` |

### Count-only live preflight qualification

Revision `452b24aec` passed the native fleet fixture and all 27 package
protocol test files. The fixture verified identical pinned, read-only SSH
requests from the two report commands in alias order. It exercised
insufficient space by itself and overlapping with a changed proposal. An
unavailable host took precedence over a changed proposal. Local digest,
pin and receipt completeness failures produced no JSON and made no SSH calls.

Both packaged OpenSSH guest pairs passed under QEMU 11.1.3. The AArch64 HVF
and x86-64 TCG runs took 99 and 259 seconds, including guest tool builds
and boot media assembly. Each run checked the exact count-only JSON and
exit statuses 0, 1 and 3 for two ready hosts, a changed lock on the second
host, and a stale proposal on the first host after a partial rollout.
The existing detailed report, interactive retries and package audits also
passed. Physical fleet qualification remains open.

The source patch, inputs, host tools, native workspace and guest command
logs are in
`~/.local/state/vinix/section18-fleet-preflight-export.CbvFow/qualification.tar.gz`.
Its SHA-256 is
`1597be1d301b7b18b350f6b7956c92ef8c67d4353db275082e015fa3786ed328`.
The complete guest archives are in the adjacent `full-guests` directory.
All three durable archives passed byte and metadata comparison against
their original workspaces.

| Complete guest archive | SHA-256 |
| --- | --- |
| `aarch64.tar.gz` | `1f2ed9cd6d11d8e2ba610f62d46e079d8e2c0b1346163b054c004a78485d4ff9` |
| `x86_64.tar.gz` | `f058a6dab0fe4b350240fad993774f6453cedbf4a14a79a148cdda70d7c6d3b7` |

### Saved rollout result qualification

Revision `845915619` passed the native fleet PTY fixture. Existing files,
symlinks, invalid approval digests and noninteractive calls reached no SSH
connection. A local interruption during the second apply left a private
checkpoint with the first host confirmed, the second unconfirmed and no
terminal exit status. The fixture checked the approved receipt digest, the
complete host ordering, the per-host checkpoints and all three terminal
exit statuses. The x86-64 Linux workstation tool also linked statically.

The AArch64 HVF and x86-64 TCG fixtures each passed with two pinned packaged
OpenSSH guests. Both saved the rejected password attempt, the blocked
preflight, the partial rollout and the fully confirmed retry with the new
approval digest. The package audits verified the corresponding installed
state.

The source patch, binaries, native fixture, guest logs, saved checkpoints
and verified inventories are in
`~/.local/state/vinix/section18-fleet-result.mBWh2Y/qualification.tar.gz`.
Its SHA-256 is `bd6bd9b06a7cd0491053d4a674a3b52bd7bf6be0abafbad5e1ce3cc394154649`.
The complete guest workspaces are retained alongside the archive. Both
typed inventories were checked against the original workspaces.

| Complete guest workspace | Inventory SHA-256 |
| --- | --- |
| `arm-qualified` | `4d35b33f6d2119c224842e983c89eaa2c5dd257d68c37a601272f8f8d36f4add` |
| `x86-qualified` | `8bb855d23fec8a858bd07d2162154492f5db3e62e450cb2253713b7d4c6b5477` |

### Offline rollout result inspection qualification

Revision `7e3f4d455` passed the native PTY fixture and reprinted the last
complete checkpoint byte for byte for all 14 retained results. They include
six native outcomes and four outcomes from each packaged OpenSSH guest
pair. The replay used an empty executable search path. Both original guest
workspaces matched their recorded typed inventories before the results and
approved reviews were copied. The x86-64 Linux workstation tool linked
statically.

The native fixture exercised an incomplete trailing line, the single-host
final confirmation and terminal checkpoint, invalid approvals, altered
completed records, a reordered alias list, skipped transitions, repeated
terminal history, an oversized file, and unsafe file types or permissions.
Refusals left standard output empty and made no SSH calls.

The source patch, logs, binaries, native fixture, exact retained captures and
their replay outputs are in
`~/.local/state/vinix/section18-fleet-inspect-result.NjEoUv/qualification.tar.gz`.
The archive passed complete byte and metadata comparison and has SHA-256
`5a1c962b8a8de3fd67dbcb1ff1cd31900568b1f4934ca844c9fd0e23c7e86d14`.

### Count-only rollout result qualification

Revision `043bc450d` passed the native fleet PTY fixture. The fixture checked
exact count-only output for successful and failed runs, blocked preflights,
and an interrupted run with one confirmed and one unconfirmed host. It also
checked the initial all-skipped checkpoint, a torn final line and a
single-host confirmation. Both readers rejected altered completed records,
invalid approvals, unsafe files and impossible transitions with empty
standard output and no SSH calls.

An offline replay verified all 14 retained results, including six native
outcomes and four outcomes from each packaged AArch64 and x86-64 OpenSSH
guest pair. It checked the exact count-only JSON and preserved each detailed
inspection byte for byte. The two original guest inventories verified, and
the x86-64 Linux workstation command linked statically.

The native fixture, replay inputs and outputs, tested binaries, and complete
source patch are in
`~/.local/state/vinix/section18-fleet-export-result.MJsiIW/qualification.tar.gz`.
The archive passed complete byte and metadata comparison and has SHA-256
`a7c20cd81a7e4a599d9d0ebce42519e3aa6374ed8839b0a5fd9f106a2a9789ad`.

### Offline rollout comparison qualification

Revision `088b62ced` passed the native fleet PTY fixture. The comparison
reported sorted alias changes, different blocked exit statuses, and a
finished-to-unfinished transition with unchanged host statuses. A torn
final write preserved the prior checkpoint. Malformed complete records,
changed aliases, public journals and unapproved receipts left standard
output empty.

Replays of retained AArch64 and x86-64 packaged OpenSSH journals passed
with an empty executable search path. They verified the exact JSON for
both scopes and refused comparisons between the original rollout and a
separately approved recovery rollout. Both architecture captures also
passed AddressSanitizer and UndefinedBehaviorSanitizer. The x86-64 Linux
workstation command linked statically.

The source patch, fixtures, logs and tested binaries are in
`~/.local/state/vinix/section18-fleet-compare-results.KrF6TS/fleet-result-comparison.tar.gz`.
The archive SHA-256 is
`df26289e25248ff444dda90c0af6b24044498bec985707cde2864fb9e397ba38`.
A fresh restoration matched all 257 typed inventory entries and reproduced
the retained comparison outputs byte for byte.

### Count-only rollout transition qualification

Revision `5326cdb7b` passed the native fleet PTY fixture. Exact JSON checks
covered all six directions, identical host states with different attempt
outcomes, and a torn final checkpoint. Invalid histories, unapproved
reviews, and unsafe journal permissions returned empty standard output.

An offline replay of the retained AArch64 and x86-64 packaged OpenSSH
journals passed in standard and AddressSanitizer and UndefinedBehaviorSanitizer
builds with an empty executable search path. The replay checked forward and
reverse comparisons and refused to combine an original rollout with a
separately approved recovery. The x86-64 Linux workstation tool linked
statically using temporary space on a RAM disk.

The source patch, tested binaries, complete native fixture, captured inputs,
and replay outputs are in
`~/.local/state/vinix/section18-fleet-result-changes.aBfeOu/fleet-result-changes.tar.gz`.
Its SHA-256 is
`a2e62f6114290559b2084a28bdb72cbc741d5e3a23e18ef4c713053bdd3d772e`.
A fresh restoration matched all 284 typed inventory entries and reproduced
the retained replay outputs byte for byte.

### Checkpoint recovery audit qualification

Revision `8e3c66d93` passed the native PTY fixture. It selected only the
unconfirmed alias in failed and interrupted rollouts, kept the saved files
byte-identical, and handled blocked and complete results without an SSH
executable. A malformed history, public result file, changed approval,
changed local lock, or changed host pin reached no SSH connection. Unavailable
and incomplete remote audits left standard output empty.

Fresh packaged OpenSSH pairs on AArch64 and x86-64 checked two locked
packages per selected host. A denied apply reported drift on `first`.
The partial rollout isolated `second` and refused its changed remote lock.
After restoring the lock, the original checkpoint returned drift, then
reported a match after a separately approved successful rollout. Blocked
and completed checkpoints returned `no_unconfirmed`. Both pairs also passed
the existing rollout and package integrity checks. The x86-64 Linux
workstation command linked statically.

The 679-entry archive includes the complete guest workspaces, native
fixture, executable and input hashes, replay commands, and tested source
patch. Both the retained tree and the archive passed full byte and metadata
comparison. The archive is
`~/.local/state/vinix/section18-fleet-audit-result.3i9NVu/qualification.tar.gz`
with SHA-256 `c6dc878b935af1681ef63a29019e7977f555e40196318861f2666bac5685b79e`.

### Remaining host review qualification

Revision `f45e2f0e9` passed the native workstation fixture in standard
and AddressSanitizer and UndefinedBehaviorSanitizer builds. It checked
skipped and unconfirmed host selection, an incomplete trailing checkpoint,
a completed rollout with SSH absent, and rejection of changed pins, changed
locks and incomplete proposals. The x86-64 Linux workstation CLI linked
statically.

Packaged OpenSSH pairs on AArch64 and x86-64 both exercised a partial
rollout. Recovery refused the unconfirmed host while its remote lock was
wrong. After restoring that lock, it saved a one-host receipt and applied
it with one administrator approval while the confirmed host carried a
deliberately invalid lock. The resulting checkpoint reported completion.
Both hosts matched the original approved lock in the final audit.

The source patch, executable hashes, native results and complete guest
workspaces matched
`~/.local/state/vinix/section18-fleet-review-remaining.uevjdJ/review-remaining.tar.gz`
by content and metadata. Its SHA-256 is
`54a70548cf1486b3bbbe9f4bffcd565a60a9c6593b7a7aca629c7e4a266ef6a3`.

### Checkpoint recovery audit export qualification

Revision `f16408bb3` passed the standard native PTY fixture and a replay with
AddressSanitizer and UndefinedBehaviorSanitizer. Exact JSON comparisons
checked matching, missing, and changed rows. Malformed result histories, changed
approvals, local locks or host pins, and incomplete audit coverage left standard
output empty. Completed and blocked checkpoints worked with SSH absent. The
shared package-audit decoder tests passed, and the x86-64 Linux workstation
binary linked statically.

Fresh packaged OpenSSH pairs in AArch64 and x86-64 QEMU returned two missing
rows for the unconfirmed host, refused a substituted remote lock, and returned
two matching rows after a separately approved rollout. Both pairs passed the
full fleet fixture using checksum-verified kernel and packaged OpenSSH inputs.

The retained source patch, executable hashes, native results, and two guest
workspaces matched their archive by content and metadata. The archive is
`~/.local/state/vinix/section18-fleet-export-result-audit.HpuBvq/export-result-audit.tar.gz`
with SHA-256 `729e9d4462c19ca1686ac375eba09a82571344eb5a0a0c1dab95680c50c7217b`.

### Live audit count export qualification

Revision `99b33a802` passed the native PTY fleet fixture in standard and
AddressSanitizer and UndefinedBehaviorSanitizer builds. Exact output checks
covered match, drift, unavailable hosts, and incorrect dependency coverage.
Both audit modes used the reviewed hosts in alias order, skipped an
unreviewed inventory entry, and issued no SSH requests after invalid local
input. The shared package-audit decoder passed and the Linux x86-64
workstation binary linked statically.

Packaged OpenSSH pairs in AArch64 and x86-64 QEMU returned the same four
count reports. The export counted two drifted hosts before deployment,
one drifted and one unavailable when the second lock changed, one matching
and one drifted after a partial rollout, and two matching after recovery.
An incorrect review approval left standard output empty. The unavailable
report used only the generic diagnostic on standard error.

The source patch, binary checksums, native logs, and both guest workspaces
matched the archive by bytes and metadata. The archive is
`~/.local/state/vinix/section18-fleet-export-audit-all.6ct3sV/export-audit-all.tar.gz`
with SHA-256 `e656bcaf529b928103abf95967cbe3be0c8421a84b8f568e9c7abc58efb46d07`.

### Offline recovery review qualification

Revision `e66b65433` passed the full native PTY fixture in standard and
AddressSanitizer and UndefinedBehaviorSanitizer builds. The verifier reported
both remaining statuses in alias order, accepted a changed fresh proposal
with the same locked package versions, and used the preceding checkpoint
after an incomplete final line. It rejected an added confirmed host, an
omitted unfinished host, a changed pin or remote lock path, a missing locked
dependency, altered approval or lock digests, and invalid checkpoints. The
checks used a path without SSH and preserved the inputs byte for byte.

An offline replay exercised checkpoint and review records from the retained
AArch64 and x86-64 packaged OpenSSH guest pairs. Both partial rollouts
verified only the unconfirmed second host. Both replays rejected the
original two-host receipt for a partial rollout and a new recovery for a
completed rollout. The Linux x86-64 workstation command linked statically.

The source patch, binaries, native records, and exact retained replay inputs
are in `~/.local/state/vinix/section18-fleet-recovery-verification.zzLm90/qualification.tar.gz`.
Archive verification and a fresh restoration matched all bytes and metadata.
The restored records passed the replay. Archive SHA-256 is
`6572140a72ab065f31b9dbad6bb16d7ffc08c47f0e372552ba90889b5c4deb5e`.

### Offline recovery review export qualification

Revision `5bd206270` passed the full native fleet PTY fixture in standard
and AddressSanitizer and UndefinedBehaviorSanitizer builds. Exact JSON
checks covered a failed partial rollout, an interrupted rollout with a torn
final record, and a blocked rollout with every host skipped. Refusals left
standard output empty and reported the same generic diagnostic for an
invalid checkpoint, approval, lock, pinned host or package closure.

The standard and sanitized binaries also replayed the retained AArch64 and
x86-64 packaged OpenSSH recovery reviews with an empty executable search
path. Each approved recovery counted one confirmed and one unconfirmed host,
with two locked packages per remaining host. Both rejected completed and
mismatched rollouts. The x86-64 Linux workstation binary linked statically.

The source patch, tested binaries, logs, native fixtures and replay inputs
are in `~/.local/state/vinix/section18-fleet-recovery-counts.Q2VCzF/recovery-review-counts.tar.gz`.
A fresh restoration matched all 314 typed entries and reproduced the retained
replay output byte for byte. The archive SHA-256 is
`1412c3aa2229175423651659dfb764eed742855d3881816a1d0a50c9351e6af0`.
