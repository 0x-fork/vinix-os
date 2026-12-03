# Account and privilege tests

Boots a built kernel in QEMU with the account tools in its root file system
and a V test program as init, and judges what that program prints on the
serial port. The controller is the hardware tests'
([`tests/hardware-platform`](../hardware-platform/README.md), module
`hwhost`); `run.v` here is the suite: the scenarios, the programs and the
files. Nothing here is Python.

The [authentication frame check](../packages/auth-frame-check.md) adds repeated
allocation and interrupted-wire fixtures as root and UID 1000. Its qualification
also runs this suite's `elevation` scenario with freshly built account tools.

    tests/accounts/run --arch aarch64 --kernel kernel/bin/vinix
    tests/accounts/run --arch x86_64 --kernel build-amd64-kernel/bin/vinix --scenario elevation
    tests/accounts/run --arch x86_64 --kernel build-amd64-kernel/bin/vinix --scenario sudo

The options are the hardware tests'. Two environment variables help when a
scenario hangs: `VINIX_ACCOUNTS_ECHO=1` makes the guest repeat on the serial
port what the programs it runs print, and `VINIX_ACCOUNTS_TIMEOUT=<seconds>`
shortens the wait.

The guest (`guest/`) is init and also what the scenarios run *as an
account* to see what that account can do: `/sbin/init probe <what>`. The
image has no shell.

The separate [package runtime controller](../packages/runtime-check.md) reuses
the `packages-enforced` guest scenario with the production native sandbox. It
adds real pledge/unveil permission checks, a signed runtime dependency, payload
tamper refusal and maintenance of a running app's leased generation. The ordinary
accounts controller keeps the `packages` sandbox substitute so the identity
handoff can be diagnosed independently of the production enforcer.

The [dynamic Linux package controller](../packages/linux-runtime-check.md) uses
`packages-linux` with a target musl loader, shared V library and signed static
runner. It checks prepared-root import, ordinary sandboxed execution,
missing-library diagnostics, runtime rollback and clean uninstall.

The [persistent package controller](../packages/persistence-check.md) reuses
`packages-crash-staged`, `packages-crash-published` and `packages-crash-activated`.
Each case SIGKILLs QEMU at its transaction checkpoint and reboots the same ext2
volume, then verifies cached upgrade, rollback, uninstall, registration and
personal-file retention through the real package CLI.

| Scenario | What must hold |
| --- | --- |
| `admin` | The installed CLI exposes scoped help and read-only network status, rejects malformed arguments and denies administrative changes to an ordinary account. Successful changes name the authenticated caller in the audit log. An oversized legacy log migrates to a private previous file. A substituted symlink leaves its target untouched, and the kernel still records the decision. |
| `service-admin` | An ordinary account uses the installed admin CLI and its own password to start, stop, restart, enable and disable an existing service. The worker runs as that account. The JSON snapshot distinguishes saved enablement from the current session request. Root and a second account receive no snapshot from the ordinary account's broker. Direct public mutations and a wrong password are refused. Temporary overrides end on broker restart and saved settings survive. The root audit log records successful and refused authentication actions. |
| `sudo` | The authentication service requires administrator membership and the caller's own password, honors the login throttle, and returns the elevated command's status. The command receives literal arguments, the caller's working directory and standard streams, and a fixed root environment. Root can run a command without a password. The terminal prompt hides the password and restores echo on completion and interruption. The audit log records the caller, command name and outcome. |
| `packages` | Signed local installation through the real package CLI; a root launch re-executes it as the configured ordinary account with empty supplementary groups, empty capabilities, no new privileges and login attribution. A sandbox substitute checks the exec boundary and passes the literal document to the signed native payload, which writes private data as the user and exits with status 37. Missing launch identity fails, publisher revocation is rechecked by the ordinary child, and removal retains personal data. This checks the session handoff, not the real pledge/unveil enforcer or graphical runtime. |
| `accounts` | A registration record written the way the desktop wrote it becomes the first administrator, with the same password and the files that were kept for it under `/root/home`, now reached through `/home`. `vinix-account` adds an administrator and an ordinary account; `/etc/shadow` is 0600 and root's; homes are 0700 and their owners'. As the ordinary account: no reading or listing another home, even of a file whose own mode would allow it; no reading `/etc/shadow`; no writing `/etc`, the action directory, a program or `/home`; reading and writing its own home and `/tmp`. The administrator's account is refused the same things. `vinix-session run` gives a process with the account's three uids and gids, its groups, empty effective, permitted and bounding capability sets, `no_new_privs`, its home as directory and environment, and a private `/run/user/<uid>`; it refuses a session for root, and refuses to run for anyone but root. Locking keeps the password and stops it matching; a short password, demoting the last administrator and `vinix-account` run by an account are refused; removing an account removes its group, memberships, password record and home. |
| `elevation` | With `vinix-authd` running: each account is told its own name and whether it administers; a password is checked for its own account, for root asking and not for another account asking, right or wrong. `hostname-set` is refused to the ordinary account and to a wrong password, changes the host name and `/etc/hostname` for the administrator, and refuses an argument that is not a host name and an action that is not listed. An action is run as uid 0 with a fixed `PATH` and `HOME` and the asker's name; input for it arrives on its standard input. A `session` action is refused to an account that is not at the machine, allowed without a password to the one that is, and the file that says who is at the machine is not believed when others can write it and cannot be written by an account. An account is added through the service by the administrator and not by anyone else. One's own password is changed with the old one and not someone else's. After five wrong passwords the right one must wait, another account is not slowed, and the wait ends. The log and the failure counts cannot be read by an account; the log names who did what and holds no password. Four kinds of malformed request and six connections that say nothing do not take the service down or keep another account out. A console login refuses a wrong password, then gives a session that is the account's, with the session file naming it and gone afterwards; root cannot log in. |
| `unprivileged` | The sweep: about sixty privileged operations attempted by an ordinary account, each of which must be refused with `EPERM` or `EACCES` (or not exist at all, for the few the kernel does not have), after the harmless ones among them were seen to succeed as root. The machine has a disk, which root must be able to open and the account must not, for reading or writing; the display, the pointer and the console must be refused too. Afterwards the host name, the account files, `/tmp` and the other accounts' processes are as they were, and the controller finds every byte of the disk as it made it. |
| `seat` | Init has no login. A process without root and without a login, and a login session that does not hold the seat, are refused the display, the pointer and the console. Two sessions of one account are two logins; a session can neither relabel itself nor give itself the seat; root labels itself once and is refused the second time. With one session at the machine holding the display open: a second session that takes the seat can open the devices, the first one's read on its open descriptor and a fresh open are both refused while it does not hold the seat, both work again when root gives the seat back, and the seat is given up when each session ends. |
| `sessions` | `vinix-session manager` with stand-ins for the login screen and the desktop that speak its protocol. The login screen runs as `greeter`, as a login of its own, holding the seat; a request that is none, a wrong password, the `greeter` account and root are all refused a session. Sam logs in: a session with Sam's uid, a login number of its own, the seat, and Sam marked as the person at the machine. Sam asks to switch; Alex logs in and gets a different login and the seat. Meanwhile Sam's first process and one that left its process group and terminal session are both stopped, and neither is gone. Alex logs out; Sam logs in again and is continued in the same process and the same login, with the seat. When Sam's session ends, what it left running ends with it, nobody is marked as at the machine, and the login screen -- shown four times in all -- holds the seat again. |
| `audit` | After an account in a login session ran the sweep and gave a wrong password, and an administrator ran an action: the kernel's stream holds a refused `policy` record for the host name, restart, mount and the clock, and refused `network`, `signal`, `identity`, `seat` and `file` records, each with the account's uid, its login uid and a login session that is not the system's; the refused port is 80 and the signalled process is 1; three logins are recorded; root outside any login is recorded as allowed to set the host name; the authentication service's refusal and its run of an action are there as `service` records in the callers' logins. An account can read neither stream nor the log directory, and its attempt to report a record of its own is refused and leaves nothing. The collector writes every record once to a 0600 log in a 0700 directory, adds nothing on a second pass, and after 600 refusals between two passes writes exactly one gap whose numbers match the kernel's count; with a small size and two kept, more records leave exactly the log and two set-aside logs. |
| `keyring` | As an account in a login session, with the service running: no store, then one made (a 39-character recovery key; a second `init` refused), a secret set, read back, listed; locked, when reading is refused; a wrong password refused and the right one accepted; the password changed, the old one then refused, and a change with the wrong old password refused; a wrong recovery key refused, the right one opening the store, setting a new password and being replaced, after which the old recovery key is refused; the socket 0600 in a 0700 directory. On disk the store is the account's, 0600, one item, and holds neither the secret, the names it is stored under nor any of the passwords. Another account cannot read it; root is told it has no store. Then two logins through the session manager: the account with a store finds it open, with its secret, as soon as its session's first program asks; the account without finds none and none is made; and no keyring service is left when the sessions are over. |

## Authentication audit receipts

Revision `4fd6d3575` passed `admin` and `audit` on both AArch64 and x86-64
in QEMU using the retained managed-DNS kernels. The native `authcore` suite
also passed. Eight concurrent writers produced 800 exact records across the
current and previous logs, with both files at most 256 KiB. The tests cover
legacy and interrupted writes, private modes, link substitution and continued
kernel reporting during file failure.

The complete retained test workspace is in
`~/.local/state/vinix/section18-auth-audit-retention/audit-retention.tar.zst`.
Its SHA-256 is
`c379c054bd1ce060af7ea526eeb2e0f01c7100c28affd517c9882f8c199db90a`.
The decoded archive was checked against the complete source workspace and
includes the pinned kernel hashes, the source revision, and the guest logs.

## Service administration receipts

The `service-admin` scenario passed on AArch64 and x86_64 for revision
`fc3052969`. The guest ran the installed CLI, authentication daemon, desktop
broker and service runner. The native `desktop/tools/test-services.v` suite
also passed, including the heap checks for repeated status reads and rejected
service starts.

The complete QEMU workspaces and verified `.inventory.json` receipts are under
`~/.local/state/vinix`.

| Architecture | Workspace | Inventory SHA-256 |
| --- | --- | --- |
| AArch64 | `section18-service-admin-arm64-release` | `4246b08119b654ecea2a1032a409bbe58721fedc1bda5839bb0960ed8f307319` |
| x86_64 | `section18-service-admin-amd64-release` | `017654cd5d93966faea7f0463a44d34c2b5ff55c75d6ef84ef908dc07a40c69e` |

The same directory holds `section18-service-admin-host.log` with SHA-256
`6ee016c503165b9b340690b587358854b28da9b5c5e6e4f768183c381cc6d767`.

### Service status JSON qualification

Revision `72895fa5c` passed the `service-admin` QEMU scenario on AArch64 and
x86-64. The staged desktop broker reported stopped and running services, the
PID, the saved enablement and the current session request. The direct command
rejected an extra operand. Root and a second ordinary account received no
snapshot while the first account's broker was active. The three native parser
tests passed with ASan and UBSan under manual allocation. The existing three
service-log tests and six heap-tracked broker tests also passed.

The `vinix-admin services status-json` alias in `bf4ccc288` returned the same
bytes as the direct command on both guest architectures. The first AArch64
alias attempt staged `/usr` with mode `0700` under the adapter's umask. The replay
with the standard guest permissions passed. The x86-64 executable rebuilt from
the committed alias source matched the executable in the passing ISO.

On the physical M1, the verified AArch64 `vinix-session` binary queried the live
broker over host-key-pinned SSH as UID 1000. Its empty version `1` service array
matched the zero rows in the text output. The temporary binary was removed.

The archive `~/.local/state/vinix/section18-service-status-json.3Rvd0a.tar.gz`
records the source revisions, pinned inputs, build and guest logs, and binary
comparisons. Its SHA-256 is
`466cbe529b732560ada9ee4bec08e60f17577c1d919b7708309ec09e7368f01e`.
The archive check compared every decoded entry against the retained workspace.

### Service log JSON qualification

Revision `ab7ae5c5b` passed five focused native test files. The broker and
IPC log tests also passed under AddressSanitizer and UndefinedBehaviorSanitizer.
All six heap-tracked broker cases passed, including 100 requests in each log
format with zero retained allocations. The native broker authorization,
migration, lifecycle and network-settings checks also passed.

The `service-admin` scenario passed on AArch64 and x86-64 using pinned
`14021c7db` kernels. It checked the actual session broker as the service owner,
matched the JSON alias against the direct command, preserved the text tail,
and distinguished the byte-limit flag from a literal omission marker. Root
and a second ordinary account were refused. The x86-64 replay reused the built
guest tools on a larger APFS volume after the first ISO build ran out of
scratch space.

Run the focused scenario with the matching kernel for either architecture.

```sh
v -path '@vlib|@vmodules|tests/hardware-platform' run tests/accounts/run-service-admin.v \
  --arch aarch64 --kernel /path/to/vinix --state-dir /path/to/new-state
```

The complete guest workspaces, native results and input pins are in
`~/.local/state/vinix/section18-service-log-json.taj69U/service-logs.tar.gz`.
The durable archive was compared with the complete retained workspace.
Its SHA-256 is
`dcd849881beb64824f4a5903f3bf6bb4e2f8d909c0b1a0e8cac9a5eceafce443`.

### Service log count qualification

Revision `795c701d9` passed four focused native test files, two files with
AddressSanitizer and UndefinedBehaviorSanitizer, and the full native session
service integration suite. The broker retained zero bytes across 100 requests
in each of its three log formats. Native cases covered blank lines and
malformed broker replies.

The `service-admin` scenario passed with kernel revision `14021c7db` on
AArch64 HVF in 8.9 seconds and x86-64 TCG in 49.9 seconds. Both guests
matched the direct command and admin alias for the ordinary account, counted
an unterminated line, reported an empty log and a byte-limited tail,
and refused requests from root and the other ordinary account. The JSON
matched its count-only schema exactly. The existing text and structured tails
and the service lifecycle tests also passed.

The source patch, native checks, pinned kernels and full guest workspaces are
in `~/.local/state/vinix/section18-service-log-counts.81gv2e/service-log-counts.tar.gz`.
Complete byte and metadata comparison passed. Its SHA-256 is
`d51aa6772addf4f6cf17ee59394ac383342fc1edb2bfa31e3ac7ae388c8747eb`.

### Detailed service status qualification

Revision `1c050d09e` passed all six focused native test files, including the
legacy JSON schema and detailed-report validation. The parser and broker
authorization tests passed with AddressSanitizer and UndefinedBehaviorSanitizer.
All six heap-tracked broker tests passed. The repeated idle poll included
100 detailed requests with zero retained allocations.

The staged `service-admin` scenario passed on AArch64 in 6.8 seconds and
x86-64 in 42.3 seconds with pinned `14021c7db` kernels. The ordinary account
received matching detailed reports from the direct command and the
administrator alias before the service ran. The fixture then exited with code
23 and the alias reported its raw wait status, one restart counted against a
limit of one, and a positive remaining backoff. Both guests refused the
detailed report to root and a second ordinary account.

The complete workspaces, native logs and input pins are in
`~/.local/state/vinix/section18-service-status-detail.YEw0wJ/service-status-detail.tar.gz`.
The durable archive matched every entry in the retained workspace. Its SHA-256
is `490a22b7ba6dad6ebd0895f682fd84af1e3b32634577a62b9ed301d16e1c1d9c`.

### Service dependency qualification

Revision `65266229d` passed six focused native test files and three native
lifecycle cases with freshly built broker and runner executables. The parser
and broker authorization tests passed with AddressSanitizer and
UndefinedBehaviorSanitizer. All six broker heap tests passed, including 100
dependency requests with zero retained allocations. A native snapshot also
showed a running intermediary as unready while its transitive provider was
down.

The packaged `service-admin` scenario passed with pinned `14021c7db` kernels
in 9.4 seconds on AArch64 HVF and 94.4 seconds on x86-64 TCG. The ordinary
account received byte-identical reports through the administrative alias and
direct command. Both guests observed an initially blocked service, the full
chain ready after the provider started, and the service blocked again after
the provider stopped. The privileged and another ordinary account received
no dependency report from the owner's broker.

The complete guest workspaces, native logs and kernel pins are in
`~/.local/state/vinix/section18-service-dependencies.G5ZOzp/service-dependencies.tar.gz`.
The archive matched the retained bytes, paths, types, modes and link targets
after the durable copy. Its SHA-256 is
`30e11661981364748bbad3c5c327db1857b62b2c4ebed6af5575fbf25ecfee82`.

### Authenticated service restart qualification

Revision `051b00a84` passed 19 native unit test files and all six broker
test files, including the six heap checks. Four focused test files also
passed with AddressSanitizer and UndefinedBehaviorSanitizer. The supervisor
tests checked reverse shutdown order, recovery after an early provider exit,
provider-first startup, repeated requests, cancellation by stop or disable,
and a fresh retry budget after failure.

The installed `service-admin` fixture passed on AArch64 HVF in 7.9 seconds
and on x86-64 TCG in 86.3 seconds using pinned `14021c7db` kernels. On both,
the ordinary account authenticated one restart and observed new PIDs for the
provider and both requested dependents. The saved registry remained byte
identical. A wrong password preserved the old PIDs, and the private audit
log recorded the refusal and the successful request.

The guest build and boot evidence, native logs and kernel pins are in
`~/.local/state/vinix/section18-service-restart-action.4Uu8qi/service-restart.tar.gz`.
The archive matched both the original and restored workspace. Its SHA-256 is
`c4ae0ea3d578c58ba81eb7d042938cd2150c0eead0503fb7f2c06bd2e6225cfa`.

## Account inventory qualification

Revision `1619ade8d` passed all 11 native account, administrator CLI and
authorization test files. The focused QEMU scenario passed on AArch64 in
6.6 seconds and on x86-64 in 43.8 seconds using pinned kernels from
`14021c7db`. Both guests exercised the installed CLI, authentication daemon,
and account tool as root, an authenticated administrator, and an ordinary
account. The scenario checked UID pagination from a reversed account file,
Unicode and escaped display names, exact public JSON fields, rejection of an
overflowed cursor, the legacy text format, and audit attribution.

Run the focused fixture with a matching kernel for either architecture.

```sh
v -path '@vlib|@vmodules|tests/hardware-platform' run tests/accounts/run-account-inventory.v \
  --arch aarch64 --kernel /path/to/vinix --state-dir /path/to/new-state
```

The complete guest workspaces, native results and input pins are in
`~/.local/state/vinix/section18-account-inventory.qGg0ZN/section18-account-inventory.tar.gz`.
The durable archive was checked against the complete retained workspace.
Its SHA-256 is
`d254caf9330cf9a6bc0060b242cfb0b58dc712050eee16e427723ce144f63e2c`.
The adjacent `production-staging/` directory records both successful
production staging runs. Each staged the account and authorization tools as
static executables and installed the exact action file at mode `0644`.

## What this does not cover

No desktop and no login screen: the scenarios test the tools and the kernel
under them. The seat is tested with the framebuffer and the pointer QEMU
gives the machine and with reads; mappings, sound and a keyboard read that
is waiting when the seat moves are not. Timing is not tested beyond the
throttle's first wait.
