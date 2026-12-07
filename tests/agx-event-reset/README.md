# Event manager reset serialization

`ASAN_OPTIONS=detect_stack_use_after_return=1 v run tests/agx-event-reset/run.v`
executes the production event manager with injected lock boundaries. All 448
cases use `-gc none -manualfree`, ASan/UBSan and actual heap-backed stamp arrays.
Reset wins immediately before the selected operation acquires its lock, then
frees both arrays. Each operation must return safely without resurrecting slot
metadata, reporting readiness or exposing a stale address. Further cases reject
replacement of initialized backing before either new array is touched, and
make initialization wait on the existing lock instead of overwriting it.
These deterministic interleavings do not replace native multicore testing.

`--case 0..14` selects one operation; `--source FILE` selects alternative event
code. `AGX_EVENT_RESET_C` and `AGX_EVENT_RESET_BINARY` retain artifacts externally.
Every runner exit passes through scratch cleanup. The existing
`tests/agx-event/run.v --sanitize` separately covers normal counters, wrapping,
fence signaling, publication/admission, retained tickets and overflow storage.

`counterexamples.v RUNNER BASELINE_EVENT FRESH_EXTERNAL_OUTPUT` compiles eight
single-function reversions and requires their named failure, including the
ASan allocation/reset crash. Compiler failures do not qualify.

`check.v --native CURRENT_ARM_C BASELINE_ARM_C` checks the seven reachable native
changes: one original lock, readiness after acquisition, a scalar getter alias,
matching counter/address logic and configuration that only resets metadata and
publishes readiness last. Returning compiler temporaries are normalized only
when used by the immediate return. The entire remaining kernel C must match
after the original discard-path normalization, including teardown, queue
ownership, event tickets, layouts and allocation expressions. `--selftest`
rejects seven generated-C mutations. The original x86 C checker must also pass.
`check-allocations.v CURRENT BASELINE` requires identical allocation-site maps
and source totals for both architectures.

`qualify.v STATE` prepares a kernel build worktree from the pinned baseline
with the event source overlaid. Run it from the baseline checkout with the
event changes applied. The unchanged `tests/agx-worker/native.v` builds both
architectures and collects allocation diagnostics there.
