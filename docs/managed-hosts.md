# Managed hostname mappings

Use managed mappings to give Vinix applications stable names for internal
services. The mappings are stored in a delineated section of `/etc/hosts`.
Network clients that use the system resolver see new mappings on their next
lookup. A client with its own DNS implementation or cache may keep its previous
answer until refresh.

## Inspect and change a mapping

```sh
vinix-admin network hosts
vinix-admin network hosts-review-set build.corp.example 192.0.2.20
vinix-admin network hosts-apply-set FINGERPRINT build.corp.example 192.0.2.20
vinix-admin network hosts-review-remove build.corp.example
vinix-admin network hosts-apply-remove FINGERPRINT build.corp.example
```

Copy `FINGERPRINT` from the corresponding review. Each review displays the
normalized hostname and the previous and proposed addresses. Use a dotted
IPv4 address or numeric IPv6 address. The managed section supports one
address per hostname and up to 64 names. A name already present as a local
mapping or alias in another part of `/etc/hosts` must be handled there.

Any account can inspect or review. Applying a change through `vinix-admin`
requires an administrator password, or an existing root session. Vinix records
the action, caller and exit status in the authentication log. The fingerprint
covers the complete starting file and the proposed result. If another writer
changes the file before application, review the operation again.

Each authorized set or remove attempt also records a success or failure in
the private system journal under `hosts-mapping`. The records omit hosts,
addresses, review fingerprints and account identity. Inventory and review
commands, denied requests, and direct calls to `vinix-system` emit no apply
outcome. Root can inspect the records or export just the outcome counts.

```sh
vinix-diagnostics show --system --component hosts-mapping
vinix-diagnostics export --system --component hosts-mapping
```

The privileged action publishes the new file with an atomic rename. An existing
`/etc/hosts` must be a root-owned regular file with mode `0644`. Removing the
last map removes the managed section. The mappings survive a reboot on an
installed, persistent root filesystem. Preserve the file with other machine
configuration when replacing the root volume.

These mappings affect name lookup only. Set the upstream resolver independently
through [managed DNS profiles](managed-dns.md).

### Read the inventory and reviews as JSON

```sh
vinix-admin network hosts-json
vinix-admin network hosts-review-set-json build.corp.example 192.0.2.20
vinix-admin network hosts-review-remove-json build.corp.example
```

Each command writes one version 1 JSON object. The inventory's `entries`
array lists managed `host` and `address` pairs in file order. An empty
managed section yields an empty array. Reviews contain the normalized
`host`, `old_address`, `new_address`, and `fingerprint`. An addition has a
null `old_address` and a removal has a null `new_address`.

The JSON commands use the same checks and caller permissions as the text
commands. Pass the JSON fingerprint to the existing administrator apply
command with the reviewed hostname and, for a set operation, the address.

## Qualification

The host profile tests and static builds passed on 2026-12-01. The
`managed-hosts` account scenario from `f79425baf87e16a4c79de8eb6eacabdb0972cba6`
passed in both QEMU guests using the section 18 account harness registration.
It checked ordinary-account review and denial, refusal of direct writes and
stale reviews, administrator approval, libc resolution, removal, and audit
attribution. The guest tests used the locally retained section 17 SSH kernels.

The complete execution bundles and their sibling `.workspace-sha256.json`
receipts are under `~/.local/state/vinix`. The inventory check covered the
retained files, modes and link targets.

| Guest | Bundle | Inventory SHA-256 |
| --- | --- | --- |
| aarch64 | `section18-managed-hosts-arm64` | `b1a8fa184d53eb0008abf89527ee0b0e3b1da4d5946aad640d1d93d16f53ec80` |
| x86_64 | `section18-managed-hosts-amd64` | `edb6c154c20c01102d7e959791ddd75ff07c432dd73740ce0f1907f5587e4cf9` |

### JSON inventory and review qualification

Revision `65adb3b26` passed seven native hostname, DNS, CLI and authorization
test files. The hostname module also passed with address and
undefined-behavior sanitizers. Tests checked an empty inventory, canonical
IPv6 addresses, explicit null addresses for additions and removals, and
matching text and JSON fingerprints.

The `managed-hosts` scenario passed on AArch64 HVF and x86-64 TCG using the
retained `c69c7fb04` kernels. Both guests checked caller permissions and
rejected a path override and a reserved hostname. The inventory listed only
the managed mapping.
The authorized set and removal actions accepted JSON review fingerprints,
the account fixture rejected a stale review, and libc resolved the installed
mapping before removal.

AArch64 passed the standard account harness and the focused replay. The
focused replays used the rebuilt guest fixture, administrator CLI and system
tool with verified authorization binaries from the managed DNS run. The
duplicate standard x86-64 run was stopped during ISO assembly after the
focused scenario passed.

The complete archive matched the retained source patch, tool hashes, kernel
pins, test logs and guest workspaces. It is
`~/.local/state/vinix/section18-managed-hosts-json.WuCvZX.tar.gz` with SHA-256
`10d70e057513695fa36a1c2f258e5f7358b54c680de73c373c8e71c173f1fba4`.

### Managed hosts apply journal qualification

Revision `aaaf83a2a` passed 14 native test files and all 21 manual-free journal
cases with heap tracking. Two test files also passed under AddressSanitizer
and UndefinedBehaviorSanitizer. The Linux-target fixture passed its type check.

The managed-hosts scenario passed in AArch64 HVF and x86-64 TCG guests using
the pinned `c69c7fb04` kernels. The focused replays used fresh stock scenario
init binaries and freshly linked authorization daemons with checksum-verified
support tools from the managed DNS outcome run. The duplicate full builds
were stopped during unrelated package staging.

Both guests verified zero managed-hosts outcomes from ordinary socket denials,
direct root set and remove, and read-only inventory and reviews. Authorized
set and remove each recorded one success and one failure. The private journal
used fixed fields and root-only access. Its export contained just the four
counts, and the detailed authentication log retained the actors and results.

The verified archive contains the source patch, kernel and tool hashes, build
logs and both guest workspaces. It is
`~/.local/state/vinix/section18-hosts-outcomes.wFG3Zg.tar.gz` with SHA-256
`152c805291eea2c9feebb17974f703f2dbddf794e467723941a004164ac745f4`.
