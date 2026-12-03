# Compare fleet directory receipts

Use `vinix-ssh-directory` to compare two retained
[fleet directory reviews](remote-organization.md#review-ssh-enrollment-across-pinned-hosts).
When accepting each receipt, inspect its scope and retain the SHA-256 from
`--inspect-fleet` with your review records. Supply those recorded digests and
put the receipts in the order you want to review them.

```sh
vinix-ssh-directory --compare-fleet \
    previous-ssh-review "$previous_receipt_sha256" \
    current-ssh-review "$current_receipt_sha256"
```

The command validates both private receipt directories and accepts the
comparison only if it can match the recorded digests. Both receipts must
have the same LDAP server and port, PEM trust bundle digest, search base and
SSH user authority fingerprint. They must list the same host aliases with
identical inventory rows, including the administrator, endpoint, pinned
Ed25519 host key and lock path. The order of hosts and accounts can vary.

The TSV starts with a version line, followed by both receipt digests and
the column names. The remaining rows list changes sorted by host alias and
account name. A mismatch or invalid receipt exits with an error before
writing the report.

- `added` and `removed` describe a host's local enrollment inventory for
  the selected SSH user authority. The previous or current columns are
  empty where the enrollment is missing.
- `changed` indicates a change to the directory result (`match`, `drift` or
  `absent`), the directory principal or the local enrollment. An absent
  result shows `-` for the directory principal.
- `enrollment-changed` is `true` when the account is present in both receipts
  and its enrollment snapshots differ, including a change in revision with
  the same principal. Account names are compared within each host alias.

Comparison reads the saved files offline and leaves the receipts and hosts
intact. To withdraw an enrollment, inspect the current receipt and use
`--select-fleet-review` with the current inventory and its approved receipt
digest to select a single `absent` result. Authorize the account withdrawal
on the pinned host using the existing reviewed withdrawal procedure.

## Export shareable fleet change counts

Use the same approved inputs to export one versioned JSON object for a
support or fleet report.

```sh
vinix-ssh-directory --export-fleet-changes \
    previous-ssh-review "$previous_receipt_sha256" \
    current-ssh-review "$current_receipt_sha256"
```

The object contains `format` (currently `1`) and four counts. `added`,
`removed`, and `changed` count the same host-account rows as the detailed
comparison. `enrollment_changed` counts the subset of changed rows whose
local enrollment snapshot differs. A comparison with no changes returns
four zeroes. Both receipts and their full scope are verified offline before
the result is printed. An invalid comparison exits with status 1 and empty
standard output.

## Export shareable repeated directory findings

Use two approved fleet receipts to count repeated LDAP absence and principal
drift without including private enrollment details in the report.

```sh
vinix-ssh-directory --export-fleet-repeated-status \
    previous-ssh-review "$previous_receipt_sha256" \
    current-ssh-review "$current_receipt_sha256"
```

The JSON report contains `format` 1 and three counts. `hosts` counts all
hosts in the verified scope, including hosts with an empty enrollment
inventory in either receipt. `repeated_absent` and `repeated_drift` count
the same host and account pairs as the detailed repeated lists. Each pair
must have the identical enrollment in both receipts. Drift also requires
the exact same replacement principal, including case. Counts reflect
agreement between the two supplied receipts.

Both receipts are verified offline against their approvals and must cover
the same LDAP source, SSH authority, and pinned host scope. A refusal
exits with status 1 and empty standard output.

## Export the status of one fleet review

Use the original inventory and the approved receipt digest with an explicit
list of one to eight host aliases. The aliases must cover the receipt
exactly, and every selected inventory row must match its recorded host
pin. The inventory can also contain hosts outside the selected scope.

```sh
vinix-ssh-directory --export-fleet-status fleet.tsv ssh-review \
    "$receipt_sha256" alpha beta
```

The JSON object has `format` 1 and counts for `hosts`, `empty_hosts`,
`match`, `drift`, and `absent`. An empty host has a verified row and no captured
enrollments for the review's authority. An absent result means a captured
local enrollment had no directory match. The export reads the saved
receipt and inventory offline. An invalid digest or scope exits with
status 1 and empty standard output.

## List absences in an approved fleet review

Use the same inventory and full alias scope as the status export to list
the recorded directory absences by host and account.

```sh
vinix-ssh-directory --list-fleet-absences fleet.tsv ssh-review \
    "$receipt_sha256" alpha beta
```

The tab-separated report starts with `vinix-ssh-reconciliation-fleet-absences`
and format version `1`, followed by the `host` and `account` header. It lists
only those two fields for each absence, sorted by host alias and account name.
A review with no absences returns the two header lines. The command verifies
the approved digest and all selected inventory pins, including empty hosts,
offline before writing output. Invalid input returns status 1 with empty
standard output.

Use an individual pair with `--select-fleet-review` to prepare its detailed
review. The withdrawal requires separate authorization on the pinned host,
which rechecks the enrolled account and its revision.
[Review SSH enrollment across pinned hosts](remote-organization.md#review-ssh-enrollment-across-pinned-hosts)

## List repeated absences across approved fleet reviews

Compare two approved reviews to find host and account pairs that are absent
from the directory in both reviews and still have the same local enrollment
snapshot, including the UID, enrolled principal and revision.

```sh
vinix-ssh-directory --list-fleet-repeated-absences \
    previous-ssh-review "$previous_receipt_sha256" \
    current-ssh-review "$current_receipt_sha256"
```

The tab-separated report starts with `vinix-ssh-reconciliation-fleet-repeated-absences`
and format version `1`. The next lines identify the two receipts by digest and
name the `host` and `account` columns. Rows are sorted by host and account.
When no pair qualifies, the report contains the four header lines. Both reviews
must pass the same LDAP, SSH authority and host pin checks as `--compare-fleet`.
Invalid input exits with status 1 and empty standard output.

The saved receipts have no capture timestamps. Matching rows describe agreement
between the supplied receipts, and byte-identical receipts can be compared.
Use `--select-fleet-review` on the current approved receipt to prepare an
individual withdrawal subject to separate host authorization.

## Select one withdrawal from two approved fleet reviews

Use the two approved receipts directly when preparing one of the repeated
absences for withdrawal.

```sh
umask 077
vinix-ssh-directory --select-fleet-repeated-review inventory.tsv \
    previous-ssh-review "$previous_receipt_sha256" \
    current-ssh-review "$current_receipt_sha256" alpha alice > alice.alpha.review.tsv
```

The command checks both private receipt digests and requires the same LDAP
source, SSH authority and pinned host scope. The current inventory row for
`alpha` must match the reviewed row. Both approved reviews must report
`alice` as absent on that host, with the same local enrollment snapshot.
The tool prints both approved SHA-256 values, the selected destination and
its host key pin on standard error. Standard output contains the same
single-account absence report as `--select-fleet-review`. A refusal exits
with status 1 and empty standard output.

The verified host still requires separate authorization and checks the
current enrollment before applying the withdrawal.
[Review and apply a selected absence](remote-organization.md#review-ssh-enrollment-across-pinned-hosts)

## List principal drift in an approved fleet review

List the host and account pairs whose recorded local SSH enrollment principal
differs from the principal returned by the directory.

```sh
vinix-ssh-directory --list-fleet-drift fleet.tsv ssh-review \
    "$receipt_sha256" alpha beta
```

Supply the approved receipt digest and the full list of reviewed host aliases.
The tool verifies each selected inventory row against the approved receipt
before printing a tab-separated report. Its first line is
`vinix-ssh-reconciliation-fleet-drift` and version `1`. The next line contains
`host`, `account`, `local-principal`, and `directory-principal`. Rows are
sorted by host and account, and the two principals retain their original case.
A review without drift returns just the two header lines. Invalid input
exits with status 1 and empty standard output.

The command reads the saved review offline and lists only the mismatches.
Keep its account and principal names with the private review. Use the report
to investigate before deciding how to update an enrollment.

## List repeated principal drift across approved fleet reviews

Compare two approved reviews for host and account pairs with the same drift
result, unchanged local enrollment snapshot and identical directory principal.
UID and enrollment revision must agree, and principal comparisons preserve
case.

```sh
vinix-ssh-directory --list-fleet-repeated-drift \
    previous-ssh-review "$previous_receipt_sha256" \
    current-ssh-review "$current_receipt_sha256"
```

The tab-separated report begins with
`vinix-ssh-reconciliation-fleet-repeated-drift` and version `1`. The next
lines list both approved receipt digests and the `host`, `account`,
`local-principal`, and `directory-principal` columns. Rows are sorted by
host and account. When the two reviews have no identical drift, the report
contains only the four header lines. Invalid approval or a difference in
LDAP source, SSH authority or pinned host scope exits with status 1 and
empty standard output.

The comparison reads both private receipts offline. Receipts have no
capture timestamps, so the report records agreement between the supplied
reviews. Keep the report with the private review records.

## Select one principal change from two approved fleet reviews

Use an explicit host and account from the repeated drift list to save the
individual review for a separately authorized principal change.

```sh
umask 077
vinix-ssh-directory --select-fleet-repeated-drift inventory.tsv \
    previous-ssh-review "$previous_receipt_sha256" \
    current-ssh-review "$current_receipt_sha256" alpha alice > alice.alpha.review.tsv
```

Both approved receipts must cover the same LDAP source, SSH authority and
pinned hosts. The current inventory row for `alpha` must match its approved
row. The two reviews must record drift for `alice` on that host and agree
on the UID, enrolled principal, user CA, enrollment revision and replacement
LDAP principal. The principal comparisons preserve case.

Standard output contains one ordinary SSH directory review with the verified
local enrollment and replacement principal. Standard error reports both
approved receipt digests and the exact destination and host key pin. A
refusal exits with status 1 and writes no review.

On the pinned host, `vinix-account ssh-update-principal-reviewed alice` reads
the saved review from standard input. It requires separate authorization and
checks that the enrolled account still matches the review.
[SSH account administration](remote-organization.md)

## Verification

The native V suites exercised the change rows, reordered receipts and
scope checks. The built command compared a retained AArch64 fleet directory
receipt with itself, refused a wrong digest and another SSH user authority
with empty report output, and reproduced the single-account selector's
output from the prior build. The live LDAP fixture passed all 36 checks.

The tested sources are revision `745e38a7f248e643cdd53dce2d93b832411346bd`
with the retained `source.patch`. The build, test logs and command output
are in `~/.local/state/vinix/section18-fleet-compare.G8PyB8`. The SHA-256 of
the verified `checksums.sha256` is
`8e5c17821063c2e00de7962ac0a88e88175537e6a0603f45a39fc0637240e1f0`.

### Count-only export qualification

Revision `301e11247` passed three native test files, including with
AddressSanitizer and UndefinedBehaviorSanitizer. The mixed native fixture
checked one addition, one removal, three changes and one changed local
enrollment. The live LDAP fixture passed all 36 checks.

With an empty executable path, the newly built command exported four zeroes
from each unchanged retained AArch64 and x86-64 OpenSSH and TLS LDAP receipt
pair. Both detailed reports matched the previous executable byte for byte.
Separate test copies with the last host's enrollments removed counted two
removals in one direction and two additions in the other. For both captures,
wrong digests on either side, a different SSH user authority, a digest-pinned
change to the last host's inventory row, and a digest-pinned truncated
receipt all returned status 1 with empty standard output.

The source patch, binaries, captured inputs, logs and fixture workspace
matched the private archive
`~/.local/state/vinix/section18-directory-export.6xtmvK.tar.gz`.
Its SHA-256 is `1a0122b73f4726f4d1b36b81992b42ade2a68441ea26e478ef2dd045bd36bad3`.

### Count-only fleet status qualification

Revision `e712b6f4a` passed all three native test files, including with
AddressSanitizer and UndefinedBehaviorSanitizer. The native fixtures checked
that the selected aliases cover the receipt exactly and that every field in
the pinned host row is verified, including for hosts with no enrollments.

With an empty executable path, the built command read the retained AArch64
and x86-64 OpenSSH and TLS LDAP captures. Each counted two hosts, one match,
one drift and two absent results. Reordering the aliases kept those counts.
A separate copy of each receipt with one verified host's enrollments removed
counted one empty host and one absent result. For both captures, a wrong
digest, a partial or duplicate alias list, a digest-pinned change to a host
row, and a digest-pinned truncated receipt returned status 1 and empty
standard output.

The source patch, binaries, captured inputs and replay logs matched the
private archive
`~/.local/state/vinix/section18-fleet-directory-status.mxCSXN.tar.gz`.
Its SHA-256 is `2f3dbc707ab222c9b20ebbb3aa2ac3ce6014c39f1c4840dabada614d0e93002f`.

### Fleet absence list qualification

Revision `e9354e93f` passed all three native test files, including with
AddressSanitizer and UndefinedBehaviorSanitizer. The tests covered stable
ordering across hosts and accounts, header-only output, omission of matching
and drift results, and exact approved scope and inventory pins. The live
LDAP regression passed all 36 checks.

The offline replay used retained AArch64 and x86-64 OpenSSH and TLS LDAP
captures and an empty executable path. Each architecture produced exactly
two host-account pairs in either selection order and one when the second
host had no enrollments. A wrong digest, partial or duplicate selection,
changed inventory row, and truncated receipt all returned status 1 with
empty standard output. Both individual selectors for each capture matched
the prior command's standard output and standard error byte for byte.

The source patch, test logs, binaries, input receipts and replay outputs are
in `~/.local/state/vinix/section18-fleet-absences.Wzivb3/fleet-absences.tar.gz`.
The archive passed full byte and metadata comparison and has SHA-256
`659bf4843683f69e25ca31e1150da363361630d23339150a9530ed5c85bda058`.

### Fleet drift list qualification

Revision `218329561` passed all three native test files, including with
AddressSanitizer and UndefinedBehaviorSanitizer. The tests checked host
and account ordering, case-preserving principals, header-only output,
private receipt permissions and the full approved inventory scope.
The live loopback LDAP regression passed all 36 cases.

The built workstation command read retained AArch64 and x86-64 OpenSSH and
TLS LDAP receipts with an empty executable path. Each produced one exact
drift row in either host order. The report had only its headers when the
second host had no enrollments. A wrong digest, partial or duplicate scope,
changed pinned host row, and truncated receipt returned status 1 with empty
standard output for both captures. The existing absence report and
individual withdrawal selector also passed their retained replay.

The source patch, binaries, receipts, logs and test workspaces matched
`~/.local/state/vinix/section18-fleet-drift.bEHg5Q/fleet-drift.tar.gz` by byte content and metadata.
Its SHA-256 is `8d97d98625e73366fdf77a92d792500db274ea6cc499b66ba84326b45d2754bb`.

### Repeated fleet absence qualification

Revision `ae547532c` passed all three native test files, including with
AddressSanitizer and UndefinedBehaviorSanitizer. The native cases covered
sort order, header-only output, independent host and account matching, and
omission after a UID, enrollment revision or directory status change. The
live loopback LDAP regression passed all 36 checks.

The command replayed retained AArch64 and x86-64 OpenSSH and TLS LDAP
receipts with an empty executable path. Each architecture returned the two
unchanged absences when both inputs used the full receipt. Both input orders
returned one pair when one receipt showed an empty second host. Wrong
digests on either side, a changed pinned host row, and a truncated receipt
returned status 1 with empty standard output. Both existing comparison
reports, the absence and drift lists, and the withdrawal selector passed
their retained replays.

The patch, binaries, input receipts and test logs are in
`~/.local/state/vinix/section18-fleet-repeated-absences.Y0vu1H/repeated-absences.tar.gz`.
The archive and a fresh restore matched all bytes and metadata. The restored
command and inputs replayed successfully. The archive SHA-256 is
`129419d5c736074baeb529a6dab0bf3c9ea174d96053717b5f36c485f89bba4f`.

### Repeated fleet withdrawal qualification

Revision `bcb763437` passed all three native test files, including with
AddressSanitizer and UndefinedBehaviorSanitizer. The cases rejected changes
to the selected UID, enrolled principal or revision, and absences recorded
for the account on a different host. The separate live loopback TLS LDAP
and reconciliation fixture passed all 36 checks.

Each retained AArch64 and x86-64 OpenSSH and TLS LDAP capture produced four
host-bound selections. Their standard output matched the single-review
selector byte-for-byte. Standard error included both approved receipt digests
and the exact destination pin. Nine controls per architecture refused with
empty standard output, including a missing absence on either side, changed
inventory or receipt host rows, mismatched approval, and a truncated receipt.
The earlier comparison and list commands also passed their retained replays.

The source patch, inputs, binaries and logs are in
`~/.local/state/vinix/section18-fleet-repeated-selection.n8GZai/repeated-selection.tar.gz`.
All 380 inventory entries matched the fresh restore. The restored command
and fixtures passed the selection replay again. The archive SHA-256 is
`273c014ac5ad7eb1e088202a3ccc4f08e647f5b3a2b348e37745b243f44ae5c6`.

### Repeated fleet drift qualification

Revision `7f93b5441` passed all three native test files and their
AddressSanitizer and UndefinedBehaviorSanitizer replay. The tests covered
sort order, exact case, host and account binding, and omission after a
change to the UID, local principal, revision or directory result. The
separate live loopback TLS LDAP regression passed all 36 cases.

With an empty executable path, each retained AArch64 and x86-64 OpenSSH
and TLS LDAP capture produced one exact drift row when compared with
itself. Comparing a review of an empty second host in either direction, or
changing only the directory principal's case, produced header-only output.
Both captures refused wrong digests on either side, a changed pinned host
row and a truncated receipt with empty standard output. Prior comparison,
list and withdrawal selection replays also passed.

The evidence is retained at
`~/.local/state/vinix/section18-fleet-repeated-drift.tBQ7As/repeated-drift.tar.gz`.
All 702 inventory entries matched a fresh restore, and the restored command
and fixtures passed the repeated drift replay. The archive SHA-256 is
`100113afc0fa9ca2450177a3906718c63d6cd29fa6021c9e953d737bd4ec4cb6`.

### Repeated fleet principal change selection qualification

Revision `31e0ef36bf4d0e6d6ddddab38317d200567cd2ec` passed all three native
test files normally and with AddressSanitizer and UndefinedBehaviorSanitizer.
The live loopback TLS LDAP fixture passed its 36 existing cases.

The workstation replay used retained AArch64 and x86-64 OpenSSH and TLS
LDAP receipts with no executables on its search path. The selected review
matched the existing individual selector byte for byte. Standard error
reported both approvals and the pinned destination. Twelve controls per
architecture refused with empty standard output, including an unmatched
enrollment, case-only principal changes and altered inventory. The existing
list and absence selection replays also passed.

The durable archive is at
`~/.local/state/vinix/section18-fleet-reviewed-drift-31e0ef36b/workstation-drift-selection.tar.gz`.
The fresh restore matched all 791 typed entries and passed selection again
on both retained receipts. The durable archive SHA-256 is
`9a194af3515e02f7c3421c37feb98762c9a10748748032ad747838ec7dd4bc1a`.

### Repeated directory count export qualification

Revision `23cb79e15` passed all three native test files and their
AddressSanitizer and UndefinedBehaviorSanitizer replay. The local TLS LDAP
regression passed all 36 cases.

The retained AArch64 and x86-64 OpenSSH and TLS LDAP captures each produced
four exact JSON reports with an empty executable search path. Reviewing an
empty second host on either side preserved the verified host total and
reduced the repeated findings. A case-only directory principal change
removed its repeated drift. Both captures refused wrong digests, a different
pinned host row, and truncated receipts with empty standard output.
The previous comparison, list and selection workflows also passed.

The durable archive is at
`~/.local/state/vinix/section18-fleet-repeated-status.OnTmUO/repeated-directory-counts.tar.gz`.
A fresh restoration matched all 859 typed entries and passed the
count-only replay again on both retained inputs. The archive SHA-256 is
`191275f0a77589858ea33e3b978f1eb5da0d4f96e629877ed11e1f15c5032068`.
The inventory SHA-256 is
`9fa8e0e1eb82442cad77f4ed6d50889f24390670852c560f4e46dbfed474dcbd`.
