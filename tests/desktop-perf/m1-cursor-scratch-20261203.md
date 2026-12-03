# M1 compositor memory and redraws

The physical M1 booted using the explicit external GOP handoff at
2560×1600×32. `/dev/display-hpd` reported `disconnected`. The reload used the
same boot profile and the Apple G13G renderer.

Large redraws allocated temporary GPU buffers between submissions. The
compositor now reuses the 8 MiB scratch pool as batches finish. Explicit
canvas patches remain valid until commit. The compositor and its native app
processes also borrow pointer dispatch wrappers during each event, removing
the retained interface allocations on pointer movement.

The offscreen replay rendered eight overlapping image layers at 2560×1600 on
the physical M1. Each measurement
uses the median of 16 frames after four warm-up frames. Both variants
produced the same pixel checksum, `e959bd2d87b87242`.
[Replay source](../../gfx/tools/m1-scratch-replay.v)

| Replay | Peak scratch | Median frame |
| --- | ---: | ---: |
| Temporary allocations | 32 MiB | 17.62 ms |
| Reused staging | 8 MiB | 10.23 ms |

Activity Monitor and Settings were open in both live samples. Resident
memory uses the resident page count from `/proc/PID/statm` with 16 KiB pages.
GPU memory is the resident system memory from the compositor's DRM fdinfo.

| Live desktop | Time | Median RSS | Peak RSS | GPU memory at end |
| --- | ---: | ---: | ---: | ---: |
| Before reload | 29.96 s | 174.66 MiB | 174.97 MiB | 48.16 MiB |
| After reload | 50.17 s | 59.75 MiB | 60.05 MiB | 23.92 MiB |

An earlier sample of the original process reached 247.45 MiB with Witty also
open. Mapping snapshots caught a 70 MiB change in GPU mappings on that boot.
The reload released the old process's retained heap as well as installing
the allocation fixes. The after-reload sample covers the first minute.

The cursor and framebuffer suites passed, including patch ordering after a
scratch refill and zero retained allocations across 100 pointer moves.
All three gfx test files passed. The hardware replay measures redraw time.
Physical cursor-to-display latency was not measured.

The live ARM64 build used Vinix source base `869d95c9df34` plus this patch and
linked at `-O1`. The original desktop SHA-256 was
`59addf8a2e4e74f935e32755c6b7e89c564d656fec1f43f918f83b1d50a010bc`.
The installed and running replacement both matched
`ca1b17e7c06722f7e889cfd2c3933e0ff96539bd08c25bbd106a787136e6b9d3`.

Evidence is archived at
`/Users/alex/.local/state/vinix/m1-cursor-memory.a9NPig/m1-cursor-scratch-evidence.tar.gz`.
Its SHA-256 is `9000ea5643da001c7b00fcad97c9196207a292692ceab6b28c9c4acfb1cb1f82`.
