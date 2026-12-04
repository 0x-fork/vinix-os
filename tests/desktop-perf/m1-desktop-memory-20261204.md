# M1 desktop resident memory

The physical M1 was running the Apple G13G renderer at 2560×1600 with Witty,
Settings and Activity Monitor open. The original compositor from
`e6873cb99880` had 91,024 KiB resident in `smaps`. Reloading that same
binary brought it to 84,656 KiB. The three apps reopened after each reload.
Witty's original btop process ended during the first reload.

| Build | Compositor RSS from `smaps` |
| --- | ---: |
| Original running session | 89.3 MiB |
| Clean reload of the original binary | 82.7 MiB |
| Build-time translation catalogs | 73.0 MiB |
| Build-time catalogs and scaled PNG icon cache | 58.8 MiB |

The final build's nine `/proc/PID/stat` samples over 40 seconds ranged from
60,176 to 60,432 KiB, with a median of 60,304 KiB (58.9 MiB).
The framebuffer and DRM mappings accounted for 40,400 KiB both after
the control reload and after the final reload.

The build now parses the translation catalogs and plural forms once. All
11,289 entries matched the source catalogs, including plural lookups. The
allocation trace identified the installed 1254×1254 FuseCode icon as the source
of a retained full-size raster and older inflate buffers. The desktop now
inflates PNGs into a fixed-size buffer and caches the samples used at the
requested drawing sizes. The installed PNG decoded to the same pixel checksum
with both decoders. All 10 icon tests and 7 capture tests passed. The existing
Settings search, localization and Start menu memory test failures reproduced
on the corresponding baselines.

The final ARM64 build used source revision `c6310342b7f7`. The installed and
running executable matched SHA-256
`a7a15bc7a0781af87f4c96140866db0767f80c900ebc32f4e5a19bf24e707715`.
The deployment used the running M1's RAM-backed root.

Evidence is archived at
`~/.local/state/vinix/m1-desktop-rss-dec04.10mQDV/m1-desktop-memory-20261204.tar.gz`.
Its SHA-256 is `cf6cfd4745c4d5bdab4095df1e7e81759ce2f171dcf4bcfa4e755535fc28b0aa`.

## Smaller AGX staging pool and heap reclamation

The same machine later measured 63,536 KiB (62.0 MiB) in `smaps`. After the
reload, 13 `/proc/PID/stat` samples over 60 seconds measured 50,384 to
51,136 KiB, with a median of 50,864 KiB (49.7 MiB). The next `smaps`
snapshot also showed 50,864 KiB. Witty, Settings and Activity Monitor
reopened with the Apple GPU active at 2560×1600.

The desktop now uses 1 MiB of reusable AGX staging space. Larger borrowed
sources use the renderer's CPU path. With no pending frame and five seconds
without input, the main loop can return unused pages through musl's
`malloc_trim`. It calls the allocator at most once every 30 seconds. DRM
resident mappings fell from 24,432 to 17,184 KiB in the process snapshots.

All 31 gfx tests and the cursor suite passed. The physical M1 replay
produced identical pixel checksums at both staging budgets. For eight
opaque client-sized windows with glyph masks, median frame time went from
12.35 to 8.34 ms. Eight overlapping 1024×1024 alpha layers exceeded the
smaller budget and exercised the CPU fallback, taking 53.60 ms per frame
with the smaller budget and 10.26 ms with the original. The compositor
uses that alpha operation for its 32×32 raster patches.

The live ARM64 build used source revision `d10b8342d34a`. The installed and
running executable matched SHA-256
`539f492a6226796d1f85816f7d773d13fd5a2cc85396adaecb5801beef7c7fc7`.
The deployment used the running M1's RAM-backed root.

Evidence is archived at
`~/.local/state/vinix/m1-desktop-50mb.9RL5i2/m1-desktop-50mb-evidence.tar.gz`.
Its SHA-256 is `8d097cd79646912d5e826ff2f68306d381fefd7b58d6c269208c63174f275782`.

## Reusing the scanout during quiet frames

Before this reload, the physical M1 compositor had 53,520 KiB (52.3 MiB)
resident in `smaps`. With Witty, Settings and Activity Monitor open at
2560×1600, the final build's 13 `/proc/PID/stat` samples over 60 seconds
ranged from 35,040 to 35,216 KiB. The median was 35,104 KiB (34.3 MiB), and
the following `smaps` snapshot showed 34,816 KiB (34.0 MiB).

The compositor can draw into the existing scanout after five quiet seconds
on a compatible single display. It preserves the existing pixel packing on
the M1's 10-bit scanout. Window drags, sustained large redraws, Aero glass
and screen sharing use the buffered path. DRM reported 1,232 KiB
resident while idle, down from 17,232 KiB before the change. The
[test window](m1-scanout-window.v) submitted 20 large frames. DRM residency
returned to 17,232 KiB during the redraws and fell back to 1,232 KiB after
they stopped.

All 32 gfx tests and the desktop cursor, glass and screen sharing clipboard
suites passed. The live ARM64 build used source revision `ffc31a21e047`.
The installed and running executable matched SHA-256
`8d9d96e698f8a645dcc2a1f1446b769e7560f58e0aa5ac689d9bd89952be26b2`
after the temporary deployment files were removed. The deployment used the
running M1's RAM-backed root.

Evidence is archived at
`~/.local/state/vinix/m1-desktop-40mb.F6fPdW/m1-desktop-40mb-evidence.tar.gz`.
Its SHA-256 is `10a4d48e363264e82738a9febbeb7765a5e824f701000e401606e05d563486d6`.

## Idle fullscreen flicker

The physical M1 was still running the scanout-reuse build from `ffc31a21e047`.
With the terminal maximized and idle, a read-only scanout probe compared
384 pixel positions away from the taskbar. Across 13,392 samples in 14 seconds
it found 98 changes affecting more than 48 positions, in bursts about a
second apart. The largest changes affected 304 positions. The probe recorded
only counts and timings.

The idle renderer composited wallpaper and background windows directly into
the displayed image before painting the terminal. Revision `ff66b218e598`
composes idle redraws in a temporary CPU canvas, then copies the completed
damage to the display. The regression test checks that the scanout stays
unchanged during composition and that presentation matches a full render
after cursor movement. The cursor, glass and screen sharing clipboard suites
passed. The ARM64 build succeeded. The M1 subsequently rejected SSH shell
and command requests, blocking deployment and the live comparison.

Evidence is archived at
`~/.local/state/vinix/m1-idle-blink.ykXQHv/m1-idle-blink-evidence.tar.gz`.
Its SHA-256 is `e760e13b52744c60ff5750f17052fcaf6544e73eb88c80e02f48ace85b559772`.

### Verification after SSH recovery

SSH resumed after the M1 restarted. Its boot log matched the ELF segment
layout of the older `e6873cb99` firmware-boot kernel, and the fresh boot
reported 34 resource accounts and zero denials. The M1 accepted the
replacement `fa9fd46e0695` ELF through the warm loader. The boot ID stayed
the same during staging.

The installed and running compositor from `ff66b218e598` matched SHA-256
`a4fb339b5cf13f4338869b2ecd35363099c28b4e26c2789384b7f4410ca8d6c1`.
The 14-second framebuffer check on the reopened desktop recorded zero broad
changes in 13,561 samples. The earlier idle session had 98 such changes.

Evidence is archived at
`~/.local/state/vinix/m1-idle-blink.ykXQHv/m1-ssh-recovery-evidence.tar.gz`.
Its SHA-256 is `b4c171ad44b65c843c716a3f9cad4fd93c9847d2565ccda23f3f78da9e54bc2e`.

### Reapplying the optimized desktop after a firmware boot

The M1 booted the original `e6873cb99` desktop from its initramfs. Before
reload, `smaps` showed 91,968 KiB (89.8 MiB) resident, including 28,464 KiB
of DRM mappings. The running and installed binaries matched the original
EFI bundle's compositor.

Reinstalling the verified `ff66b218e598` build brought the median RSS to
39,040 KiB (38.1 MiB) across 25 samples over 120 seconds. The range was
38,912 to 39,088 KiB, and a separate `smaps` snapshot matched the upper
sample. DRM mappings fell to 5,184 KiB in `smaps`. The M1 kept its
2560×1600 display and photo wallpaper. Witty and Settings reopened after
the reload. The existing btop process ended. A 14-second scanout check
recorded zero broad image changes.

The replacement boot payload is
`~/.local/state/vinix/m1-desktop-rss-90.zZZDdI/optimized-initramfs.tar.gz`.
Its SHA-256 is `f10a8c3bfaf9234a5add098230413319b928c4b819f8932cc4682d443bf1745a`.
The member comparison verified all 4,277 entries against the original boot
archive, with only `/usr/bin/vinix-desktop` replaced. The M1 desktop payload
preflight passed. The physical EFI partition was unavailable for installation.

Evidence is archived at
`~/.local/state/vinix/m1-desktop-rss-90.zZZDdI/m1-desktop-rss-recovery-evidence.tar.gz`.
Its SHA-256 is `ec04e8c29747fccbe69e8cf9ba46a6f0b29df1e76f72f213a411f372b82d1809`.

### Idle scanout reuse with Aero glass

The M1 was still running the optimized build from `ff66b218e598` on the
same boot, now with the Windows 7 theme. Seven samples over 30 seconds
gave a median RSS of 87,008 KiB (85.0 MiB). The snapshot showed a
16,000 KiB GPU canvas, a 3,616 KiB mapping for an Xvfb framebuffer whose
path had been removed, and 19,984 KiB in anonymous 128 KiB mappings.

Revision `ab54a74bc342` releases the GPU canvas during quiet periods
with Aero glass. Its redraws still use a temporary offscreen canvas.
Glyphs that sample beyond the repainted rectangles read from the
displayed frame. The compositor also unmaps deleted Xvfb files during
idle cleanup.

After reload, 13 samples over 60 seconds ranged from 42,528 to
42,976 KiB (41.5 to 42.0 MiB), with a median of 42,976 KiB (42.0 MiB).
DRM residency fell from 21,232 to 5,248 KiB. Witty, Settings and
Activity Monitor reopened with the same theme and photo wallpaper.
The previous btop process ended. The 14-second scanout check recorded
zero broad changes in 13,567 samples. The running and installed
executables matched SHA-256
`dee5b25f01cd82b3bd27f2add22c12fbc9e63f07dc17b5aefe0ebd69254bb834`.
The installation used the running M1's RAM-backed root.

The cursor, glass and screen sharing clipboard suites passed. They include
pixel comparisons for glass redraws and a test for unlinked Xvfb mappings.

Evidence is archived at
`~/.local/state/vinix/m1-desktop-rss-86.QAe4kj/m1-desktop-aero-memory-evidence.tar.gz`.
Its SHA-256 is `e3b1b3ed5945f5ed15b9f8d1b2260cf3485613daa8019249d94cf43ea93e0bf5`.
