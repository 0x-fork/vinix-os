# Live Activity Monitor installation

Run the fixture with an AArch64 Vinix kernel, a production desktop initramfs,
and a published Activity Monitor binary and its version marker.

```sh
v -cc clang -enable-globals \
  -path '@vlib|@vmodules|.|tools|tools/packages|desktop/tools|tests/linuxkpi|tests/hardware-platform|build-support' \
  run tests/activity-monitor/live-sync/run.v KERNEL DESKTOP_INITRAMFS \
  PUBLISHED_ACTIVITY VERSION /path/to/new-state
```

The controller uses the hardware fixture's AArch64 compiler and QEMU setup.
Use a short state path for the QMP socket. The controller boots a private
copy of the image with its production init and packaged desktop. It stages
`vinix-files-sync` from the checkout and replaces the optional release-check
helper with a guest observer. The guest receives an ephemeral QEMU user
network and an isolated host package server.

The observer waits for graphics mode, verifies the packaged Activity Monitor
bytes, and reports that there is no live version marker. Only then does the
host publish the new binary and version. The guest checks the installed
executable's SHA-256, mode and ownership, the version marker, and the
packaged desktop's hash. The controller requires guest-initiated shutdown
and refuses a reported compositor restart.

## Qualification

Fixture revision `d565dcf0a` passed two AArch64 HVF boots with the retained
November 28 production desktop archive. The first installed the split CPU
time build from `1602fe4b0` with version `1242166480 18441376`. The second
used the fresh kernel with the peak-memory field and installed the Activity
Monitor from `c4d4bae2f` with version `3885143696 18442352`. The guest read
back the exact published builds and kept the packaged desktop executable.
QMP recorded guest-initiated shutdown on both boots.

The source patch, input pins, staged files, linked observer and boot logs
are in `~/.local/state/vinix/section18-activity-live-install.chcjdU`.
The verified sibling `.inventory.json` has SHA-256
`979b985fcb7b9383fb8388dff450c229642ea460e2a6bcab2fd70408b31352f5`.

### Group population build

An isolated AArch64 HVF guest installed the Activity Monitor build from
`567be6312` with version `1833701981 18464480`. The replay rebuilt the
baseline archive from the verified retained desktop stage and its original
init, and used the retained peak-memory kernel. The normal sync helper
installed the published binary after the guest reported its packaged
baseline. The observer verified the binary's SHA-256, version, file mode
and ownership, and the packaged desktop's checksum. QMP recorded
guest-initiated shutdown.

The baseline, published bytes, source patch and guest workspace matched
`~/.local/state/vinix/section18-activity-population-install.19rV3w.tar.gz`.
Its SHA-256 is `47158ae9df7dd52556945bc15f70576d343c2e95b7a860277f1070fe8731f287`.

### Group controller lists build

An isolated AArch64 HVF guest installed the Activity Monitor build from
`33a4405c7` with version `2084082637 18468208`. The replay verified and
reused the live-sync runner, desktop baseline archive and kernel from the
group population installation. The observer checked the packaged baseline,
then verified the installed binary's checksum, version, ownership and mode
and checked the packaged desktop's checksum. QMP recorded a guest-initiated
shutdown.

The published bytes, retained input pins, source patch and guest workspace
matched `~/.local/state/vinix/section18-activity-controllers-install.t096VW.tar.gz`.
Its SHA-256 is `cd10fa6ff1a0d648950884a43db2690bad9973769a9fb297142bb71f0358d3e6`.

### Effective cpuset build

An isolated AArch64 HVF guest installed the Activity Monitor build from
`403c62b7e` with version `4276380059 18473208`. The replay reused the
verified kernel, desktop baseline and runner from the group population
installation. The guest checked the installed executable, version,
ownership and mode, and verified the packaged desktop's checksum. QMP
recorded guest-initiated shutdown.

The published executable and guest workspace are part of the
[effective cpuset qualification archive](../README.md#effective-cpuset-qualification).
