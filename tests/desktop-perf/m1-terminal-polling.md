# M1 desktop terminal polling

SSH samples of the live M1 on December 3, 2026 put `vinix-desktop` at
9.7–14.2% of one CPU over short intervals with Witty and btop open. The
installed desktop used the software renderer. With Witty minimized and Activity
Monitor and Vox open, 1,679 of 2,000 syscall samples showed the compositor
waiting on Activity Monitor's response pipe. A symbolized stack placed the
wait in construction of the Activity Monitor window.

The older Witty protocol can keep reporting a pending redraw until the
compositor requests a new tree. Quiet and hidden terminals now use a 100 ms
poll interval. Visible terminals still poll on the active cadence while
handling input or output, and revealing a terminal forces a poll. The idle
loop skips closed remote applications when calculating its next deadline.

The candidate AArch64 build used source base
`65adb3b26ef389f287fefa592abc33b41df5b048` and the archived source patch.
It returned a successful native Clock handshake when run over SSH on the M1.
The terminal and diagnostic IPC checks passed on the host. The broader IPC
suite passed the new polling checks and then timed out waiting for the Files
fixture's first tree on two runs.

One QEMU round per scenario used the installed M1 binary as the baseline,
with six seconds of measurement for each build.

| Scenario | Baseline compositor CPU | Candidate compositor CPU |
| --- | ---: | ---: |
| Idle | 0.20% | 0.20% |
| Open apps | 1.06% | 1.42% |
| Drag | 3.55% | 2.85% |

Both builds completed all three scenarios. The binaries used different source
revisions, so isolating the polling change requires a matched comparison.
The active M1 still ran the original binary at the end of testing because
the SSH account requires sudo authentication to replace it.

Evidence is retained at
`/Users/alex/.local/state/vinix/m1-desktop-cpu.CMnlGd/polling-evidence.tar.gz`
with SHA-256 `a9289cf883380a8f8cbb5692d08d40b8d4fc17b8664384e6d1e1b9ffe1d1a808`.
The candidate executable has SHA-256
`cdd5f7a610d341a6e92bba15f575569a29bbe21025920b493d9132698aaa7a28`.
