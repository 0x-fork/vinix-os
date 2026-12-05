# Apple DCP internal-panel backlight

Vinix has a hardware backlight transport for base M1/t8103 machines. It
boots DCP through RTKit, completes the versioned IOMFB shared-memory handshake,
preserves m1n1's inherited framebuffer and locked display-DART mappings, and
submits brightness-only swaps. Once firmware publishes the internal backlight
service and `Brightness_Scale`, the driver creates `/dev/apple-panel-bl` for the
desktop Display settings page.

The M1 EFI desktop deployment enables the driver for the built-in panel:

```sh
./scripts/deploy-m1-efi.sh --desktop-initramfs --apple-dcp /path/to/mounted/esp
```

The deployment writes `vinix.apple_dcp=1` and keeps the firmware display mode.
If the panel goes blank during boot, select **Vinix without Apple DCP** in
Limine, or redeploy with `--no-apple-dcp`. The `desktop-brightness` profile
starts DCP on the firmware's primary output. The default `desktop-gpu`,
`desktop` and `desktop-wifi` profiles enable automatic output selection and
start DCP when using the built-in panel. The `desktop-basic`, `desktop-sound`
and `studio` profiles skip the DCP probe. Shell deployments can request it
with `--apple-dcp`.

Add `vinix.apple_backlight_boost=1` to a Limine entry to raise brightness by
two desktop steps (10 percentage points) on that boot. The internal-panel DCP
driver must come online and report a brightness level. The increase is capped
at the panel's writable maximum. Use Limine's temporary entry editor for a
single boot.

To try the built-in panel path for one boot on an existing automatic install,
edit the **Vinix** entry in Limine and remove `vinix.display=auto`. Keep
`vinix.apple_dcp=1` on the command line.

The transport supports t8103 internal panels and the 12.3 and
13.3/13.5-compatible IOMFB layouts advertised by the m1n1 device tree. The
M1 Air can also use the transport for optional native panel modesetting.

## m1n1 handoff on the M1 Air

On J313, `boot handshake timed out waiting for HELLO` can persist after a
Vinix redeploy. The Vinix EFI deploy script leaves m1n1 in place. An older
m1n1 can start the DCP handshake and fail to grant its boot buffers when the
DCP DART is locked. The next kernel then inherits a lit framebuffer and a
DCP that does not respond to an RTKit wake. The Aurora fork tested a change
that extends the existing DCP tables and reserves the new pages for the next
stage. [Aurora locked DCP DART change](https://github.com/omacom/m1n1/commit/7e00d5484e12de88b6b319c61d1b04ad0d57d1c2)

For the J313 boot image layout with device trees followed by gzip-compressed
U-Boot, extract `m1n1.bin` from the official `m1n1-stage2-v2.0.1.zip` asset
and prepare a candidate using a copy of the installed `/m1n1/boot.bin`.
[Asahi Linux m1n1 2.0.1 release](https://github.com/AsahiLinux/m1n1/releases/tag/v2.0.1)

```sh
v run tools/apple-backlight/replace_m1n1_stage2.v \
    boot-original.bin m1n1.bin test-stage2
```

The tool writes `test-stage2/boot.bin` and prints the image and retained
payload checksums. Keep the original image for restoration before replacing
`/m1n1/boot.bin` on the mounted EFI partition. The replacement takes effect
on the next firmware boot. Check the version that actually handed off to
Vinix with `grep 'm1n1: booted stage 2' /proc/bootlog`. Then check for
`/dev/apple-panel-bl` and verify that changing brightness in Settings changes
the physical panel.

The December 3, 2026 J313 check used Vinix `a486039a5` and installed m1n1
`v1.4.21`. The kernel adopted both locked DART roots and timed out waiting for
`HELLO`. The candidate built from `7e00d548` preserved all 23 device trees and
U-Boot byte for byte. The running Mac stayed on its original boot, so physical
brightness remains unverified with the candidate. The external evidence archive
is `~/.local/state/vinix/m1-brightness-redeploy.ZCanHa.tar.gz` with SHA256
`856de85238416677c8c81eeb64b7cbd35530ea51897f6ab517961452a76a064a`.

The replacement candidate uses official m1n1 `v2.0.1` (`5e3a756398`) with
the same device trees and U-Boot. The release asset checksum matched and
both parts of the candidate passed byte-for-byte readback. Hardware testing
is pending. The external evidence archive is
`~/.local/state/vinix/m1-brightness-m1n1-2.0.1.J5ZesW.tar.gz` with SHA256
`28d6e18dd9166ff8303ebec1b961b7a6a86aa7663b300a6b33be46f1705afcd7`.

A later SSH readback after the M1 restarted still matched the installed
`v1.4.21` image. Vinix reported the EFI partition read-only. Repacking the
readback with the official `v2.0.1` release produced the same candidate
checksum. The boot-log version check passed under ARM64 QEMU with a device
tree carrying the m1n1 version property and a kernel built from `5ad326506`
plus the logging change. The readback, candidate and test logs are retained
with checksums in `~/.local/state/vinix/m1-stage2-check.l0hiyN/`.

## What is implemented

`kernel/gpu/dcp/backlight/core/core.v` is native V with no heap allocation,
MMIO, firmware messaging, or floating point. It provides:

- Asahi's packed calibration-table interpolation for 2–509 nits, further bounded
  by the panel maximum and any lower firmware write limit. For the J313 M1 Air
  panel, Linux-Aurora found that firmware rejects requests above 394 nits.
  This limit leaves inherited brightness and firmware readback intact.
- Little-endian, unaligned-safe updates of **only** `bl_unk`, `bl_value` and
  `bl_power` in the verified 12.3 and 13.3 wire-layout families. Unknown layouts
  and short buffers fail without modifying the buffer. The host tests derive
  the offsets independently from packed reference structures.
- Strict whole-write decimal parsing, bounded inputs and range checking.
- Coalesced requests, at most one active brightness transaction, unique retry
  tokens, rejection of stale/duplicate completions, retained requests after
  failure and suspend, and an optional brightness increase at boot.
- Separate requested and firmware-reported brightness. A successful submission
  never invents an actual measurement. Property 15 is divided by the nonzero
  `Brightness_Scale` supplied by the transport.

`kernel/gpu/dcp/backlight/backlight.v` adapts the core to Vinix's resource
and devtmpfs interfaces. The real t8103 transport registers it only after a
successful firmware handshake. It creates a character device gated to the active
seat, invokes the scheduling hook outside its state lock, supports offset-aware
text reads, and refuses writes while offline. The resource and callback context
have boot lifetime. The driver registers one internal panel at boot.

The core is platform-independent and tested directly with V. State is stored
inline in the resource; there is no opaque C allocation or custom C ABI.

`kernel/gpu/dcp/backlight_transport.v` provides the hardware backend. It
discovers both DCP and PIODMA DARTs from DT relationships. It accepts the DMA
window in a five-argument `iommus` specifier or the older provider property
`apple,dma-range` for a one-argument DCP specifier. It adopts locked m1n1
page tables, installs reserved firmware mappings, services RTKit buffers and
IOMFB callbacks, validates firmware-requested MMIO mappings, and runs a polling
worker so a brightness write does not depend on compositor activity. Any
protocol error poisons the session and takes the character device offline.

IOMFB firmware can acknowledge a command with a zero-length mailbox message.
Vinix validates the acknowledgement against the outstanding command and reads
its reply from that command's shared-memory slot. Commands issued during
callbacks use the next aligned slot in the same transmit buffer.
[m1n1 IOMFB trace decoder](https://github.com/AsahiLinux/m1n1/blob/main/proxyclient/hv/trace_dcp.py#L744-L789)

The transport allows a bounded wait after power-on for the backlight match and
scale callbacks. It also requeues the last user request when firmware requests
brightness restoration (IOMFB D593). Linux-Aurora's J313 cold-power-on workaround
clears scanout before powering the panel off and relies on DRM modesetting to
bring it back. That recovery requires display ownership beyond Vinix's current
inherited-framebuffer path.

## Hardware status and scope

The linked ARM64 kernel builds, and the platform-independent protocol/layout
tests pass. Physical M1 validation is still required for brightness changes,
readback, idle updates, failure handling, and resume. On a successful boot the
kernel prints:

```text
dcp-backlight: /dev/apple-panel-bl online (write limit ... nits, scale ...)
```

If that line is absent, collect the relevant lines from the laptop's Terminal:

```sh
grep -Ei 'apple bring-up|dcp|dart:' /proc/bootlog
```

These messages show whether DT discovery, DART handoff, RTKit boot, or the
IOMFB callback handshake failed. On an RTKit timeout the log names the
missing handshake reply and records the DCP CPU and mailbox status.

On a J313 booted with only the native panel framebuffer, append
`vinix.apple_dcp_recover=1` to the Limine entry to try one DCP CPU reset
if the initial RTKit wake receives no messages. The driver uses the CPU
reset described by the device tree and keeps the inherited display
mappings. The **Vinix without Apple DCP** entry remains available for
display recovery. [m1n1 DCP startup](https://github.com/AsahiLinux/m1n1/blob/v2.0.1/src/dcp.c)

On December 4, 2026, the J313 boot log confirmed m1n1 `v2.0.1` and
selection of the internal panel. The DCP wake still timed out before HELLO.
The ARM64 build, the RTKit transcripts and the backlight tests passed with
the recovery change applied to `4f02ed613`. The M1 accepted a one-time
recovery test kernel for warm staging, then refused the handoff because
the running DCP did not acknowledge quiescence. The boot ID stayed the same.
The recovery path still requires a physical firmware boot. The build,
SSH evidence and checksums are in
`~/.local/state/vinix/m1-dcp-live-dec04.sYJPlk/`.

On December 2, 2026, an M1 Air running Vinix 0.1.0 reported a 2560×1600
firmware framebuffer. Its boot log showed a DCP RTKit timeout before
protocol negotiation and no `/dev/apple-panel-bl`. The bounded wake
polling and failure diagnostics built for ARM64 from `bc371fd1b` plus
this change. The sanitized RTKit tests covered delayed and silent wake
replies. The live capture, build, and checksums are in
`~/.local/state/vinix/m1-backlight-rtkit.kLjPDO/`. Physical testing of
the diagnostic build is pending.

For a physical check, boot the M1 Air on its internal panel. Read
`/dev/apple-panel-bl`, write two separated levels within its reported range
from a privileged shell, and watch the panel and `actual_nits` settle after
each write. The visible backlight must change. Aurora has seen J313 firmware
accept levels and report readback while its backlight remains at the inherited
level. [Aurora J313 power-on sequence](https://github.com/omacom/linux-aurora/blob/bed544bdf93a496ebf70ba180923bab12b6e01cf/drivers/gpu/drm/apple/dcp.c)

In the desktop, press each of the built-in brightness keys and hold one for
repeat. The requested level should step by five percentage points until it
reaches the slider limit. Check this with Terminal focused as well as on the
empty desktop. Hold Fn for ordinary F1/F2 input. Release alone should leave
brightness unchanged.

External display scanout stays on the firmware handoff. The Studio Display
desktop profile can probe internal DCP when firmware supplies only the native
M1 Air panel framebuffer and both USB-C ports report no plug.

On December 3, 2026, the live J313 had one 2560×1600 GOP and reported the
external display disconnected. The installed Studio Display entry disabled
DCP and the EFI partition was read-only, with m1n1 `v1.4.21`. An ARM64
kernel built from `14a63954f` plus the panel fallback passed the host ELF
checks and matched its checksum after transfer. The running kernel returned
`ENOMEM` during staging with about 5.8 GiB free. The boot ID stayed the same
and physical brightness remains unverified. The build, boot configuration,
SSH evidence and checksums are in
`~/.local/state/vinix/m1-panel-fallback.0IrAGT/`.

## Driver contract

After identifying the internal panel, selecting a verified wire layout,
matching the backlight service, and obtaining the panel maximum and
`Brightness_Scale`, the transport calls:

```v
register_panel(layout, maximum, write_limit, scale, initial_raw, initial_known, boost_at_boot,
    context, notify) ?&Backlight
```

`notify` must queue nonblocking work, including when no other frame is pending.
It is called without the backlight lock. All V adapter methods run in task
context; interrupt handlers must enqueue work instead of taking its task lock.
The worker must avoid losing a notification arriving while a swap is in flight:
after every completion, check/prepare again until there is no pending update.
Do not spin indefinitely on a firmware failure.

For each actual swap, call `prepare_swap` with the real versioned swap structure
at the start of the full RPC input buffer. A zero token means no brightness
update. For a nonzero token, keep that exact token with the RPC completion and
call `complete_swap(token, accepted)` only after validating the endpoint,
context, request identity, response size and firmware status. Never interpret
successful mailbox transmission as firmware acceptance.

A timeout faults/quiesces the transport before reuse of a command channel or
shared buffer. The backlight core's software retry token is not a substitute
for that protocol-level recovery. Keep DMA buffers mapped/alive until the
firmware is stopped or its use of the buffers is definitively finished.

Call `publish_nits` only for decoded property-15 messages from the active
firmware session. Drop callbacks from earlier sessions, including old property
notifications (unlike completions, the property payload has no backlight token).
The firmware reports actual values; they can legitimately lie outside the
writable calibration range and must not be replaced by the requested value.

Call `set_online(false)` before suspend, reset or fault. It rejects new writes,
invalidates actual readback and cancels active software tokens while retaining
the user's desired value. After transport recovery, call `set_online(true)` and
schedule a new swap. Do not reinitialise the V state on resume, which would reset
the monotonically increasing transaction-token namespace. The layout and scale
must remain unchanged for this device lifetime; firmware upgrades require a new
boot/validated attachment rather than silently reusing an old layout.

## Userspace interface

With the driver online, the device ABI is:

```sh
cat /dev/apple-panel-bl
printf '100\n' > /dev/apple-panel-bl  # absolute nits, NOT percent
```

A read has the following shape (illustrative numbers):

```text
requested_nits=100
actual_nits=99
min_nits=2
max_nits=400
pending=0
online=1
```

`requested_nits` is `unknown` until the first user request. `actual_nits` is
`unknown` until a firmware report or a trusted initial report is available.
`pending=0` means the current request has a successful firmware response, not
that an exact luminance has been measured. Actual nits can differ due to
quantisation. A write accepts one complete decimal value with an optional
single trailing newline; it reports that the request was queued. Signs,
whitespace, NUL bytes, multiple values, off commands and values above the
advertised maximum are rejected. Separate writes are separate requests.
Reads snapshot current state per read operation, not per open file descriptor.

## Native M1 Air panel modesetting

Boot with the internal panel selected. Add `vinix.apple_dcp_modeset=1` to the
Limine kernel command line alongside `vinix.apple_dcp=1`. The M1 installer
already preserves the native boot resolution when Apple DCP is enabled. The
native path needs the J313's 2560×1600 boot framebuffer and the matching
display-DART reservation from m1n1.

Read the firmware's timing IDs and their refresh rates in millihertz.

```sh
cat /sys/class/graphics/apple-panel/modes
cat /sys/class/graphics/apple-panel/mode
```

As root, write one listed ID to queue a timing change. Read `mode` again
after it leaves `queued` or `running`. The driver reports `active` only after
firmware confirms the scanout swap. The initial inherited timing is reported
as `unknown`. A `faulted` status means firmware left the timing or scanout
unconfirmed and further mode changes require a reboot.

```sh
printf '%s\n' "$timing_id" > /sys/class/graphics/apple-panel/select_timing
cat /sys/class/graphics/apple-panel/mode
```

The driver sets the timing over IOMFB and scales `/dev/fb0` to the selected
output dimensions as the console and desktop draw into it. The mode list
contains progressive SDR RGB timings the driver can use with that buffer.
Boot without `vinix.apple_dcp_modeset=1` to use the inherited timing and keep
brightness controls. [Aurora timing parser](https://github.com/omacom/linux-aurora/blob/bed544bdf93a496ebf70ba180923bab12b6e01cf/drivers/gpu/drm/apple/parser.c),
[Asahi IOMFB modesetting and swaps](https://github.com/AsahiLinux/linux/blob/asahi/drivers/gpu/drm/apple/iomfb_template.c),
[m1n1 reserved display mappings](https://github.com/AsahiLinux/m1n1/blob/main/src/kboot.c).

Use the external display handoff profile for Studio Display. Base M1 routes
USB-C displays through an external DCP with its own link training.
[External display handoff](../../docs/apple-studio-display.md),
[Asahi display routing](https://asahilinux.org/docs/hw/soc/display-controllers/).

## Run the tests

From the repository root, without kernel dependencies:

```sh
V=/path/to/v sh tools/apple-backlight/test.sh
V=/path/to/v sh desktop/tools/test-settings.sh
v -gc none -path "@vlib|@vmodules|$PWD/kernel" -stats tests/apple-dcp-modeset/codec_test.v
```

`VFLAGS` can choose the compiler, C backend or sanitizers for generated code.
V is required; missing tools are errors rather than skipped validation.
`tools/apple-backlight/core_test.v` is staged beside the real core and run by V.

The tests cover all 508 supported nit values, golden calibration transitions,
all single-byte parser suffixes, packed V reference structs and every short-buffer
length, unchanged non-backlight bytes, atomic initialization, pending requests,
coalescing, failed transactions, stale/duplicate completions, recovery, unknown
readback, capacity bounds and token/generation overflow. They also cover the
separate J313 write limit and firmware-initiated brightness restore. The
desktop tests round-trip commands and snapshots through this actual V core.

Both the Vinix-pinned V 0.4.10 and the V 0.5.2 bootstrap run the core/client
tests. The current ui2 checkout needs the newer compiler for UI/full desktop
builds. A complete native desktop build and linked ARM64 kernel build have
passed. This is not a physical-hardware test.

## Source provenance

Primary sources inspected on 2026-09-06:

- Vinix `kernel/modules/gpu/dcp/iomfb.v`, blob
  `3e1d3f9d264fccd685d099a1a31ddb13a9011147`, and `dcp.v`, blob
  `3dc10b5d1f7beb7c45bef237dede8170bb8f719f` at the original implementation base `cf9d952376ca96af721a182b3604a07742717050`.
- Asahi Linux `drivers/gpu/drm/apple/dcp_backlight.c`, blob
  `9eb0c7d4eb5345178f802e55dc8e8a3dbdbea8cd`: calibration tables/interpolation.
- Asahi Linux `drivers/gpu/drm/apple/iomfb_template.h`, blob
  `8efab49cc53d08964a5da5476fb99c050923aaa2`: packed wire layouts.
- Asahi Linux `drivers/gpu/drm/apple/iomfb_template.c`, blob
  `cf40e273a2f43cd6576857f45e89a9edb4e5c841`: backlight-service matching,
  `bl_unk=1`, `bl_value=dac`, `bl_power=0x40`, property/scale handling.
- Asahi Linux `drivers/gpu/drm/apple/iomfb.h`, blob
  `7903fad4040677d971c1691657e56a3e3e5ee831`: message fields and property 15.
- Asahi Linux `drivers/gpu/drm/apple/iomfb.c`, `iomfb_v12_3.c` and
  `iomfb_v13_3.c`: shared-memory channel layout, nested RPC/callback handling,
  boot sequencing and versioned callback tables.
- Asahi Linux `drivers/iommu/apple-dart.c` and m1n1 `src/dart.c`/`src/kboot.c`:
  t8103 PTE encoding, locked-DART handoff and reserved display mappings.
- Vinix `kernel/modules/dev/pointerdev/pointerdev.v`, blob
  `67c3eab401ff4c071543101e4ff90efd7b847030`: resource method signatures.

Omarchy's pinned Linux-Aurora kernel documents the J313 write limit and D593
restore. [DCP driver](https://github.com/omacom/linux-aurora/blob/bed544bdf93a496ebf70ba180923bab12b6e01cf/drivers/gpu/drm/apple/dcp.c),
[IOMFB handlers](https://github.com/omacom/linux-aurora/blob/bed544bdf93a496ebf70ba180923bab12b6e01cf/drivers/gpu/drm/apple/iomfb_template.c).

Upstream source locations:

```text
https://github.com/vinixorg/vinix/tree/cf9d952376ca96af721a182b3604a07742717050
https://github.com/AsahiLinux/linux/blob/asahi/drivers/gpu/drm/apple/dcp_backlight.c
https://github.com/AsahiLinux/linux/blob/asahi/drivers/gpu/drm/apple/iomfb_template.h
https://github.com/AsahiLinux/linux/blob/asahi/drivers/gpu/drm/apple/iomfb_template.c
https://github.com/AsahiLinux/linux/blob/asahi/drivers/gpu/drm/apple/iomfb.h
https://github.com/AsahiLinux/linux/blob/asahi/drivers/gpu/drm/apple/iomfb.c
https://github.com/AsahiLinux/linux/blob/asahi/drivers/iommu/apple-dart.c
https://github.com/AsahiLinux/m1n1/blob/main/src/dart.c
https://github.com/AsahiLinux/m1n1/blob/main/src/kboot.c
```

The V core and tests are offered under GPL-2.0-only OR MIT, retaining the
Asahi contributor notice. The V adapter is GPL-2.0-or-later, consistent with
Vinix. The MIT option's text is in `LICENSE.MIT` in this directory.
