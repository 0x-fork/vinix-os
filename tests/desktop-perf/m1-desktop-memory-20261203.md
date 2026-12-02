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
