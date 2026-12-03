# M1 desktop memory

SSH snapshots of the running Apple G13G compositor showed 166,784 KiB of
resident mappings, including 32 MiB in eight GPU scratch mappings. Anonymous
mappings gained 592 KiB over the next 37 seconds. The running binary matched
the deployed build at revision `a486039a5140`.

The fix reuses compositor frame damage, framebuffer damage and window message
storage. The generated AArch64 C allocates the compositor's damage list once,
before the loop. The framebuffer test detected 1,252,800 retained bytes over
100 iterations with the earlier temporary allocations and measured zero with
the fix. The three graphics suites passed. An SSH-launched replay on the M1
recorded commands through gfx and executed them on the CPU. It verified the
rendered pixels and measured a reduction in retained scratch from 32 MiB to
8 MiB after commit.

The host tests and QEMU runner used revision `f3983b195fd2` with the recorded
patch. The AArch64 desktop candidate used the deployed source revision with
the production changes from that patch. AArch64 QEMU completed each
five-second scenario with both binaries. Its process table reported
proportional compositor memory in decimal megabytes.

| Scenario | Deployed build | Candidate |
| --- | ---: | ---: |
| Idle | 51.6 MB | 51.6 MB |
| Apps | 55.0 MB | 54.9 MB |
| Window drag | 55.0 MB | 54.9 MB |

The baseline and build evidence archive is
`~/.local/state/vinix/m1-desktop-rss.AAdriu/m1-desktop-memory.tar.gz`.
Its SHA-256 is `ad2e8ba963be1afd677a6f3bdfdfafd2469f4053ba25bc04f64ffae3c6acff1a`.

## Physical M1 reload

The candidate containing commit `3f57ed19a` was installed and reloaded over
SSH. The installed SHA-256 matched the candidate, and the compositor mapped
the new executable inode and published its ready marker. The session used
its configured software renderer and reopened Witty, Settings and Activity
Monitor. The earlier software-renderer snapshot of the old compositor showed
145,840 KiB RSS from `/proc/<pid>/stat`.

Four samples of the replacement over 69 seconds measured 75,680, 75,696,
75,712 and 75,712 KiB RSS. The page count in `/proc/<pid>/stat` agreed with
the sum of mapping RSS in `smaps`. Peak sampled RSS was 73.9 MiB.

The live evidence archive is
`~/.local/state/vinix/m1-desktop-rss.AAdriu/m1-live-reload.tar.gz`.
Its SHA-256 is `9403a54e3eaa49a63d88e2ade2eceaa552cf42961bb49a811a2f1f9b48296c48`.

## Surface redraws with Vox open

The same compositor later reached 155.11 MiB with Vox, Witty, Settings and
Activity Monitor running. A read-only sample of its 64 KiB anonymous mappings
found 514,663 live copies of untagged Vox surface paths. The renderer allocated
them while stripping the image prefix on each redraw. It now borrows the
suffix from the element. The Quick Look cache continues to own its copy.

The framebuffer test checked the rendered pixels and measured 4,800 bytes
retained over 100 redraws with the old renderer and zero with the fix. The
first ARM64 rebuild used the deployed `a486039a5140` source base and the
renderer patch, but its staging picked up the old framebuffer server. Its
installed and running executable SHA-256 was
`da24eb4894807ac49dd202281010fb66ef482ebeac68bc51a826c2acf4f0bc6c`.

The standard live reload restored the four applications with the software
renderer. Seven samples over 90 seconds measured 74.25 to 75.77 MiB RSS.
The first reading agreed with the sum of `smaps` RSS. Sampling the same
mapping class found zero retained untagged Vox paths after reload.

The evidence is archived at
`~/.local/state/vinix/m1-desktop-memory.J4BrP6/surface-redraw-evidence.tar.gz`.
Its SHA-256 is `04fdad1b4b246cde8156eca959a7444bdfc5bfe81b1ca8cf5a010cc96c4bb3be`.

## Hosted window root cleanup and final reload

The compositor transferred each hosted root's children into the window and
kept the root's copied strings behind. A heap sample found repeated
`vox-native` root IDs. The fix releases the discarded root's metadata while
leaving its child array owned by the window. The hosted-window regression
measured 1,100 retained bytes across 100 builds with the old cleanup and
zero with the fix.

The final ARM64 build restored the framebuffer server from `3f57ed19a`.
The generated poll loop borrows its application wrapper and reuses the receive
buffer. All eight framebuffer-window tests passed. The installed executable
and the running compositor matched SHA-256
`029875bf7690cf11059156d372cb56ce2cbc2dc60ae130e191dfed20215abc27`.

With Vox, Witty, Settings and Activity Monitor reopened, the seven samples
over 90 seconds measured 74.53 to 74.72 MiB RSS. The separate mapping snapshot
after the series showed 75.30 MiB RSS.

The evidence is archived at
`~/.local/state/vinix/m1-desktop-memory.J4BrP6/hosted-window-memory-evidence.tar.gz`.
Its SHA-256 is `3f582c83a385574b54454f54dd84df0f4f5f76c710abb9e5a859f3a19d8946d0`.
