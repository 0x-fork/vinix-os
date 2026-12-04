# Witty terminal image check

The ARM64 test ISO uses the Vinix 2026-11-28 live image with the rebuilt
compositor, Witty executable, and its resources. The compositor was built from
Vinix `2d19db05cf114e218955e8bdd8099319ddb0cfe4` with the Terminal launcher change
in this commit. Both architecture packages were built from Witty
`a5f12f2422fd1717dace27e33771b42545b42055` with the Alpine musl SDKs.

- Both ELF inspections show the expected architecture and static linkage. Both
  cached staging runs produced byte-identical executables. ARM64 staging
  rejects the amd64 executable.
- The ARM64 ISO reached the desktop in QEMU with HVF. The Terminal shortcut
  opened `/usr/bin/witty` with `TERM=xterm-witty`. The shell reported
  `Vinix aarch64`. Resizing changed the PTY from 19×66 to 24×75. Ctrl-C
  interrupted `sleep 20`, and the shell accepted the next command.
- The rebuilt compact archive passed `scripts/deploy-m1-efi.sh
  --check-desktop-initramfs`. The original archive was rejected for missing
  `/usr/bin/witty`. This check covers the deployment payload.

The [artifact directory](</Users/alex/.local/state/vinix/witty-terminal.kSDByl/artifacts>)
contains the test ISO, QEMU screenshot and serial log, compact archive, and
inspection results. `SHA256SUMS` has SHA-256
`e27d75c6c6e5d65d48216b9a20130a87e32b192a872f1be451dd01fb4c9fad54`.

## Hosted UI2 window title

For the title check, the ARM64 test ISO used the compositor built from Vinix
`53fc96e6c7f25f5e9bba1910517755c3d817eb9f` with the title changes in this
commit. Witty was rebuilt from `a5f12f2422fd1717dace27e33771b42545b42055`
with the same hosted backend. In QEMU, the Terminal shortcut opened a window
labelled Witty in the title bar and taskbar. The shell reported
`/usr/bin/witty` as its parent and `TERM=xterm-witty`.

The `client_frame`, `switcher`, and `i18n_apps` host suites passed. The title
checks cover legacy replies, truncated or invalid titles, and UTF-8 titles.
The [artifact directory](</Users/alex/.local/state/vinix/ui2-title.aFWqpM/artifacts>)
contains the test ISO, screenshot, serial log, and host test output.
`SHA256SUMS` has SHA-256
`14b36bda8709e27502ba91fd2ce338ef4c4079b6448e23272183647123c410b9`.

## Physical keyboard shortcuts

The ARM64 test image uses the Vinix 2026-11-28 release kernel and the live
initramfs from the hosted UI2 window-title check. The compositor was rebuilt
from Vinix `745e38a7f248e643cdd53dce2d93b832411346bd` with this change. The
ARM64 and amd64 Witty packages were rebuilt from
`a5f12f2422fd1717dace27e33771b42545b42055` with the Vinix keyboard patch.
Both passed static ELF inspection.

- On ARM64 QEMU with a VirtIO keyboard, Ctrl+Shift+T opened a tab,
  Ctrl+Page Up selected the previous tab, and Alt+2 selected the second tab.
  The two tabs showed distinct shell output.
- Ctrl+Shift+F opened search and matched text in the active pane. Escape
  dismissed it. Ctrl+C interrupted `sleep 20` and the shell accepted another
  command. Ctrl+Shift+W closed the selected tab after confirmation, and
  Ctrl+Shift+O created a split pane.
- The Witty decoder, framebuffer window, window shortcut, switcher, and client
  frame checks passed. The keyboard-layout suite hit the existing
  `missing Keyboard category` assertion on both the base and changed source.

The test ISO, binaries, QEMU screenshots and serial output, host test logs,
and checksums are saved together. [Artifacts](/Users/alex/.local/state/vinix/witty-keys.YfWniK)

## Terminal output with a full PTY queue

The guest writes 48 KiB to a raw PTY slave in one call. It waits for `POLLIN`
on the master before reading and checks the bytes it receives. The blocking
write must complete while the reader drains the queue. The nonblocking write
must make its partial output readable immediately.

```sh
v -path '@vlib|@vmodules|tests/hardware-platform' run tests/witty-terminal/run.v \
  --arch aarch64 --kernel /path/to/kernel/bin/vinix --state-dir /external/pty-output
```

Both cases failed on the ARM64 M1 deployment kernel from `a486039a5` and
passed on ARM64 QEMU with `c341a4805` plus this PTY change. The guest test
executable was byte-identical for both runs.

In the ARM64 Witty desktop image above, `btop --utf-force` initially painted
empty panels and advanced only after a click in the terminal. With the same
desktop image and the rebuilt kernel, its CPU, memory, and process panels
populated on launch and continued updating while the pointer stayed still.

The serial logs, screenshots, and checksums are retained outside Git.
`SHA256SUMS` has SHA-256
`914c587f8026239ec75f4d240aa287df9cc6abe031df134a1445e943c1cac69e`.
[Artifacts](/Users/alex/.local/state/vinix/witty-idle.Ib2NL6)

The physical M1 reproduced both PTY failures on the same boot that received
the staged `7461999fe` kernel. The fixture matched the QEMU test executable
byte-for-byte. The running kernel exposed the EFI system partition
(`/dev/ans0n1p4`) as read-only. Hardware validation of the fix requires booting
the replacement kernel after installation from macOS.

`M1-SHA256SUMS` has SHA-256
`640c74cb71a48c325ab2be861f2f4eaf3a315f0f395fb8d82388989b178e9be4`.
[Hardware logs](/Users/alex/.local/state/vinix/witty-idle.Ib2NL6)

## Shell history expansion

Sign in as an administrator whose account shell is `/bin/sh` and open Witty
from the Terminal shortcut. Run `id -u`, then type `sudo !!` and authenticate.
The first command should print the account's UID. Zsh should expand the
next line to `sudo id -u`, which should print `0`.

The ARM64 QEMU check printed `1000` and then `0`. It used Witty
`a5f12f2422fd1717dace27e33771b42545b42055` with this change and the current
Vinix sudo client and authentication daemon in the retained live image. The
baseline Witty passed `!!` literally to a shell function standing in for sudo.
An explicit `command = /bin/sh` in the Witty configuration still opened
`/bin/sh`. Both Witty builds passed their static ELF checks, and the desktop
cache tests verified that editing the patch invalidates the image cache.
[Screenshots, serial logs and checksums](/Users/alex/.local/state/vinix/witty-history.26IlpJ)

## Persistent Zsh history

Run `redraw-memory /usr/bin/witty --history` on Vinix. The fixture checks that
Zsh saves commands while the first Witty process is still open. It terminates
that process, opens a fresh one, and executes saved commands using Up and Ctrl+R.

On the physical M1 over SSH, the original configuration created no history file
for the desktop account. Vinix `bec8562e09939c571040389baa56f5258557b8c8` passed
the fixture on the persistent `/home` volume with the installed Witty
executable. The prompt cursor and redraw checks also passed. The same history
defaults were installed in the M1 account's persistent home for its current
boot image. Verification covered a Witty restart. A full M1 reboot remains
unverified.

The evidence archive has SHA-256
`adc2b33adce34b9c278d508a376acac914ff36a58de0dc9d839684dacf8927ba`.
[Evidence archive](/Users/alex/.local/state/vinix/m1-witty-history.GzjSQR/history-evidence.tar.gz)

## Zsh prompt cursor

Run `redraw-memory /usr/bin/witty --cursor` on Vinix with Witty's shell
integration installed. The fixture queries the cursor from the interactive
Zsh prompt. It expects a steady block with the default configuration, a
blinking underline when configured, and a blinking bar when the shell
cursor feature is explicitly enabled.

The previous M1 executable reported a blinking bar at the default Zsh prompt.
The ARM64 build from Witty `a5f12f2422fd1717dace27e33771b42545b42055` and
Vinix `90df094ed844cd6056cbabf4ff24d9bdd49b27c3` with this change passed all
three prompt cases on the physical M1. The live installation matched the
staged executable's SHA-256 and passed 3,000 redraw requests. The desktop
cache-key tests passed on the host.

The evidence archive has SHA-256
`f01ee1f5b0a1a665b6b2f019a110fd8e5d693b0574ce3847bf182870d33f0715`.
[Evidence archive](/Users/alex/.local/state/vinix/m1-witty-cursor.m4Dxmb/cursor-evidence.tar.gz)

## Redraw memory on the M1

Build `redraw_memory.c.v` as a Linux executable for the guest architecture
and run `redraw-memory /usr/bin/witty` on Vinix. The fixture drives the hosted
window protocol, resizes the terminal, checks that it keeps publishing
frames, and measures the Witty process's RSS after the resize. Pass
`--btop` to run the longer workload with `/usr/bin/btop`.

The original live Witty process had about 738 MiB RSS, mostly anonymous
mappings, and grew by about 2 MiB/s with btop open. In the isolated fixture,
the same executable grew from 76,032 to 120,736 KiB after 200 redraw requests.
The AArch64 cross build had omitted V's garbage collector, leaving display-tree
allocations behind on each redraw.

With bundled Boehm enabled, the packaged `/usr/bin/witty` completed 3,000
redraw requests on the physical M1 at 45,472–45,632 KiB RSS. The same binary
completed 9,500 redraw requests with btop over about 80 seconds and peaked at
59,568 KiB RSS.
The live installation uses a RAM-backed root filesystem. New desktop images
include the fix when built from this change.

The build used Vinix `0bb3970b7abd49f4a385eb1ffce2e26c82bf74b7` with this
change, Witty `a5f12f2422fd1717dace27e33771b42545b42055`, and V
`c23cc1e8421aef547fe555768709e7408c9e2eea` with the cross-build compiler fix.
The evidence archive has SHA-256
`81d8135714016bc1be9302d10568a1fd73a489168557906d1c118b58500ec74e`.
[Evidence archive](/Users/alex/.local/state/vinix/m1-witty-rss.0aHFOh/m1-witty-memory.tar.gz)

### Recheck after reboot

The M1 booted the previous initramfs and launched the pre-fix Witty binary.
After restoring the binary built with `152f3646d` and stopping the old
process, Witty passed 9,500 redraw requests with btop on the running M1.
Its sampled RSS was 46,672–58,448 KiB.

The local base initramfs matched the SHA-256 read from the M1 boot partition.
The archive comparison checked 4,266 members
and found one changed executable, Witty. The replacement passed
`scripts/deploy-m1-efi.sh --check-desktop-initramfs`. Its SHA-256 is
`0b7c837d5689cb97b8186f4ff10fb9dfb75a29f86b8cb9521792393a12974cce`.
The M1 exposes its EFI partition as read-only while running Vinix.
[Replacement boot image](/Users/alex/.local/state/vinix/m1-witty-reboot.csdMLQ/initramfs-desktop.tar.gz)

The evidence archive has SHA-256
`b28971ab8b3e5a3685c986dd348fbecff50172869560dfc44ecaf86c8b7467c1`.
[Recheck evidence](/Users/alex/.local/state/vinix/m1-witty-reboot.csdMLQ/reboot-recheck-evidence.tar.gz)
