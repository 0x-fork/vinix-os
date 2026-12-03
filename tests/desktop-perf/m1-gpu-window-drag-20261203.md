# M1 GPU window drag

The physical MacBook Air was running Vinix with its desktop set to software
rendering. An SSH-launched offscreen compositor rendered the same title-bar
motion on the CPU and on the Apple G13G GPU at 2560×1600 and 2× scale.
Timing covers tree construction, rendering, and the transfer to a
memory-backed framebuffer. Input device timing and panel scanout were
outside the replay.

## Clipping overlapped windows

When damage cut through another window, the compositor tested the full
width of each source row against the clip. A partial intersection sent
each visible pixel through the patch recorder. The recording filled the
command buffer repeatedly and produced about 23 GPU submissions per frame
with three overlapping framebuffer-backed windows. The legacy AGX replay
produced a median of 1.06 s across 26 measured frames before the 35-second
timeout. The staging fix alone took 1.07 s per frame in a shorter run.
The compositor now intersects the row with the rectangular clip first and
uses bulk draws for the visible part clear of rounded corners. Bilinear
scaling keeps the original window coordinates for sampling.

| Three overlapping framebuffer windows | Before | After both fixes |
| --- | ---: | ---: |
| AGX median frame | 1,062 ms | 31.5 ms |
| Software median frame | 53.9 ms | 25.5 ms |
| AGX submissions per frame | 22–23 | 2–4 |

These timings use the same first 26 measured frames in static AArch64 probe
builds linked at `-O1`. With both fixes, AGX completed 84 measured frames in
each of two runs without losing the device. Both final frame checksums
matched the software replay of the original code.

The renderer and window-placement suites passed. A focused utility run passed
the native-surface and XWD checks. The full utility run stopped when its
Calculator fixture could not find the clear key.

## Built-in windows and buffer staging

Two built-in windows took a median 5.0 ms per frame in software and 7.4 ms on
AGX. Their 95th percentiles were 6.2 ms and 8.1 ms.

The large-surface probe isolated a more expensive path. A 1250×850 XRGB
surface needs 4,250,000 bytes of staging, which exceeds a retained 4 MiB
scratch chunk. Repeated copies of these surfaces mapped and released GPU
buffers in every frame. Commit `8322ebbc1` lets AGX execute a copy or a 2×
nearest-neighbor expansion on the CPU when staging it would require another
temporary buffer. GPU work ahead of the copy completes in order.

| AGX workload | Before | After |
| --- | ---: | ---: |
| One 1250×850 client copy | 12.5 ms | 2.1 ms |
| Six 1250×850 client copies | 65.4 ms | 4.1 ms |

These means cover recording, submission, and the transfer out of the
compositor-sized canvas. Each build ran twice on the M1, with 32 frames per
test case per run. The updated native GPU checker matched the CPU's pixels
in 30 pictures. All three host gfx suites passed. A new regression test
checks drawing order, the large-copy path, and exhaustion of the retained
scratch pool during a 2× expansion.

The built-in window replay used desktop source `3f57ed19a` with the
offscreen harness. The three-window comparison used the same desktop base,
the gfx fix, and the compositor changes recorded in this commit. The
direct copy probe used identical source for the control and candidate,
with only the gfx fix selected in the latter. The packaged Mesa backend
failed its startup pixel check on this boot. Hardware replay used native
AGX.

Evidence is retained at
`~/.local/state/vinix/m1-window-drag.dLpDFj/m1-gpu-window-drag-evidence.tar.gz`
with SHA-256 `4d3f17174dcead7a9bfc2a1fa7e28744fd894f44b4990edb647429a0d194f56a`.
