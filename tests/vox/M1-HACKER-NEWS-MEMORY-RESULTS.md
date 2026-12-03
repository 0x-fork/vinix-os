# Vox idle memory on the physical M1, 2026-12-03

The original browser reported about 665 MiB resident with one Hacker News tab
open. A filled persistent arena chunk contained repeated copies of the RAM
label, tab close controls and toolbar assets. Each change in sampled RAM had
been rebuilding the cached browser controls. The Vinix overlay now changes
the status label in place and retains the existing chrome state comparison
for the rest of the controls.

Fresh processes used separate empty profiles, one Hacker News tab, and the same
1000 × 700 native compositor workload. Browser RSS comes from `/proc/PID/statm`
with 16 KiB pages. Timing starts when the rendered tree contains the page text.

| Build | RSS at 16 s | RSS at 56 s | Growth in that interval |
| --- | ---: | ---: | ---: |
| Original | 127.23 MiB | 150.06 MiB | 22.83 MiB |
| Fixed | 122.34 MiB | 122.47 MiB | 0.13 MiB |

The fixed build measured 122.66 MiB at 105 seconds and the rendered RAM label
continued to update. After installation, a fresh `/usr/bin/vox` invocation
rendered the page at 121.06 MiB after 24 seconds. Its `/proc/PID/exe` matched
the new binary. The existing interactive process continued to use the
original binary. The on-device change applies to the running image. The
validated ARM64 package is under `build/preinstall` in the evidence directory.

The guarded ARM64 build, 21 focused host and M1 tests, and M1 browser smoke
tests passed. The cached-label regression checks storage reuse across
multiple samples. The handshake test checks decoration flags and the title
extension emitted by the current desktop backend.

Vinix source base is `e1f5a81e9486dfe1757759d152e5e929807fed9f` plus this patch.
Both binaries use Vox source `36ef41b74ae383bf3103a3891720768a634274b1`.

- Original SHA-256 `fbc44e953f3ae41bfcc8a46e0103b6de9b618d430418d773ac364692ff9d4be9`
- Fixed SHA-256 `c391e8a76b2dda73adb5a425d53b65f9d9a5ac1b0ac3de8f6d572eb5369001c0`

The evidence archive is at
`/Users/alex/.local/state/vinix/m1-vox-memory.TF3qU9/vox-memory-evidence.tar.gz`.
Its SHA-256 is `52f61996a6e4f36bf3de2bc77bc56e18839635704dea86d5110c6503d294f4ae`.
