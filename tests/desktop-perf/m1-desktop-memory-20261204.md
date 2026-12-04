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
