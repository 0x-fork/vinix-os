# Repository Rules

## Language and tooling

Use V for implementation, generators, build and test tools, and one-off helpers
and analysis. Replace Python tools with V, including wrappers around V code.
Never write, edit, or run Python.

## Feature completion

- Commit each finished feature or fix before handoff. Review `git diff` for each
  file, then use `git commit -- <paths>` for only the files you changed.
- Prefix app commits with `Files:`, `Activity Monitor:`, or `Settings:` as
  applicable. `.githooks/post-commit` cross-compiles and publishes to the
  running QEMU guest. See `desktop/README.md`.

## Test artifacts

- Track test programs, fixtures, runners, and checkers. Keep generated results
  in external state or ignored `tests/**/results/`. Never force-add raw
  evidence, binaries, generated C, images, packet captures, firmware state,
  or build inventories.
- Store audit bundles and checksums outside Git. Commit concise reports naming
  the source revision and artifact location. Historical checkers must still
  require the complete original bundle. See `docs/test-artifacts.md`.
- Run `git config core.hooksPath .githooks`. The V pre-push check scans every
  outgoing commit, including files later deleted, and rejects generated
  results and files over 5 MiB.

## ISO releases

- Before publishing, read all commits in `git log <previous commit>..<release commit>`.
  Get the previous commit with `gh release view <previous tag> --json targetCommitish`.
- Start the Markdown file with `## What's new since <previous tag>`. Use `###`
  headings for installation, desktop and apps, hardware and drivers, kernel and
  Linux compatibility, and packaging as relevant. Summarize user-visible changes
  by topic and identify example or development-only work. End with
  `[Full source comparison with <previous tag>](https://github.com/vinixorg/vinix/compare/<previous tag>...<new tag>).`
- Pass the required file to `scripts/deploy-iso.sh --whats-new=FILE` for
  preparation or publishing. It appears first in the release notes. If omitted
  from a published release, add it with `gh release edit <tag> --notes-file <file>`.

## Mobile app updates

- For each Android or iOS app release, write matching English and Russian
  changelogs of user-visible changes since the previous public version.
- Show the offered version's localized changelog before installation wherever
  users update (store listing or in-app prompt), then again in What's New on
  first launch after a successful update. Before release, verify both languages
  and the version in both views by updating from the previous public version.

## Finding memory leaks in the kernel

The V kernel uses `-gc none -manualfree` and requires explicit frees. Measure
retained allocations on repeated paths.

1. Use `git worktree add` to isolate the kernel build. Symlink untracked
   `kernel/` dependency directories from the shared checkout. Set
   `VINIX_KERNEL_DIR=<worktree>/kernel` for the harness.
2. Boot QEMU without the desktop via
   `tests/desktop-perf/run new=<vinix-desktop> --scenarios=ops,churn,cache`.
   `ops` repeats common syscalls 200 times each (`PERF-OPS` reports retained
   bytes per operation by size class). `churn` runs each short program 300
   times (`PERF-CHURN`, `PERF-SLAB`). `cache` measures page cache cost.
   Check live objects by class in `/proc/slabinfo` and `Slab`/`Cached` in
   `/proc/meminfo`. Growth near one object per operation indicates a leak.
3. `make ALLOC_TRACK=1` tracks live slab allocations and call chains
   (`kernel/alloctrack/track_d_alloc_track.v`). Read `/proc/allocstart` to
   reset tracking and `/proc/allocsites` for live sites. Resolve harness
   `PERF-SITE` lines with `tests/kernel-allocs/sites kernel/bin/vinix < run.log`.
4. Inspect `kernel/obj/blob.c` for hidden allocations (`memdup`,
   `new_array_from_c_array`, `string__substr`, `int__str`). The kernel's V
   compiler reports few of these with `-warn-about-allocs`.
   - Non-string `'${x}'` leaks a temporary string per value even if the result is
     freed. Use `C.kprintf` to print and `lib.Text` to build text.
   - `&T{}` heap-allocates. Use stack values for temporaries.
   - Interface conversion allocates a box on the heap, even in arguments,
     assignments, and returns. A `resource.Resource` box copies 384 bytes of
     fields. Create one `box` field per object with `boxed()` and free it with
     the object.
   - Locals move to the heap when their address escapes or is passed to a
     `voidptr` parameter (e.g. `array.insert()`). Use `unsafe { &x }` or push.
   - Fixed-array and string slices copy. `[a, b]` allocates. Use `[a, b]!`.
   - Array growth retains old buffers. Pre-size or set `arr.flags |= .noslices`.
   - Waiting on `[&e]` allocates. Use `event.await_one` or `event.stack_list`.
5. Defer freeing data readers may still use through `fs.free_after_grace` or
   the removed-node queue in `kernel/fs/removed.v`. Put `@[freed]` on assignments
   whose allocations are verified freed.
6. Rerun `ops` and `churn` and require every class to stay flat. Run
   `tests/kernel-allocs/run.sh` to check V's reported sites on both architectures
   against `tests/kernel-allocs/allowed.txt`. Build with `make ARCH=aarch64` and
   `make ARCH=x86_64` and boot `--scenarios=idle,apps,drag`. Have someone
   review every new lifetime for use-after-free before committing.
