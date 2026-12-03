# Vox idle repainting on the physical M1

Vox marked every browser poll as needing a repaint. The compositor redrew the
affected window even when its pixels and controls were identical. The Vinix
overlay now compares the published pixels and serialized UI tree. The relay
serves the resulting frame from its cache and requests a 200 ms poll interval
after three unchanged frames. Input and visible changes restore the normal
cadence. The browser continues to process timers on each poll.

Fresh browser profiles used a 1000 × 700 window and received no input. The
Hacker News sample ran for 30 seconds after the page text appeared.

| Build | Polls | Repaint requests |
| --- | ---: | ---: |
| Original | 301 | 247 |
| Frame comparison | 298 | 15 |
| Frame comparison and quiet polling | 174 | 14 |

On the live desktop, CPU was measured from `/proc/PID/stat` over elapsed uptime
and is expressed as a percentage of one core. Both Vox windows, Settings,
Activity Monitor, and Witty were open for each measurement. The running
compositor used the Apple G13G `gfx` renderer throughout. The desktop session
was reloaded to start fresh Vox processes with the updated executable.

| Build | Sample | `vinix-desktop` CPU | CPU per Vox process |
| --- | ---: | ---: | ---: |
| Original | 30 s | 37.07% | 55.97–56.27% |
| Frame comparison | 60 s | 3.98% | 71.74–71.82% |
| Frame comparison and quiet polling | 60 s | 4.02% | 73.12–73.17% |
| Follow-up with the final package | 30 s | 4.13% | 73.04% |

An earlier 30-second sample of the original build averaged 30.85% compositor
CPU. The final package reduced compositor CPU by 89% against the 37.07%
sample. The reported historical 2% was below the measured result with this
window set. The live Vox processes used more CPU after the change. The
standalone idle driver measured fewer probes with quiet polling.

The guarded ARM64 build, 22 focused host tests and the bridge tests passed.
On the M1 the browser rendered a delayed JavaScript update, and its smoke
tests passed for DOM mutation, clicks, wheel input and native HTML controls.
The new relay also ran the original browser with its original poll cadence.

All browser builds used Vox revision `36ef41b74ae383bf3103a3891720768a634274b1`.
The Vinix overlay used source base `9fed9116e` plus this patch.
The installed compositor SHA-256 was
`30cafb1f00f88c2a287c7fa49e3e712d2c0345913f84e3298a8f599d19c7f6db`.
The installed Vox browser matched
`bdf4b549a2897c9f9daefc2f50ac1e5d9fe2f7b29d092639230388c26bcab89a`
and its launcher matched
`4cba2fc0a467135400dac85368c07b02319528bb3e9be42413d5cfd909362df2`.

The package is under `build/preinstall` in the evidence directory. The
evidence archive is at
`/Users/alex/.local/state/vinix/m1-idle-redraw.Q2rLgZ/m1-idle-redraw-evidence.tar.gz`.
Its SHA-256 is `0b8e00ca204d80a8b4078a9dc4db92ba810ad3d1ad008e207620c5a14f89e1f4`.
