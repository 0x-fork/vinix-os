# art2v APK fixture

The V fixture builder creates a small Android activity whose background
depends on the result of a DEX integer loop. It signs the original and
translated APKs with the same temporary certificate and verifies both
signatures and both ZIP layouts.

```sh
v -path 'build-support/android|@vlib|@vmodules' -cc cc test tools/art2v
v -prod -path 'build-support/android|@vlib|@vmodules' -cc cc -o /tmp/art2v tools/art2v
v -prod -cc cc -o /tmp/art2v-fixture tests/art2v/fixture.v
/tmp/art2v-fixture /tmp/art2v-fixtures /tmp/art2v /path/to/build-tools/35.0.0 \
  /path/to/android.jar /path/to/smali-jars /path/to/java
v -prod -path 'tests/art2v|@vlib|@vmodules' -gc none -os linux -arch arm64 -cc aarch64-linux-musl-gcc \
  -cflags '-static -Wl,-z,max-page-size=16384' -o /tmp/art2v-guest tests/art2v/guest.v
```

Copy `art2v-guest`, `original.apk`, and `translated.apk` into a Vinix ARM64
guest with the native Android runtime. Run the guest checker with the native
launcher and the directory containing the two APKs.

```sh
./art2v-guest /usr/bin/run-android /path/to/apks
```

For a dedicated QEMU guest, the checker can also run as `/sbin/init` in a
separate boot overlay with the APKs under `/opt/art2v`.

The checker alternates the launch order across five pairs. It reads the
256×192 native WS surface and requires all frame bytes to match. It also
checks that ART is mapped in both processes and the generated library is
mapped in the translated process. The serial log records the loop time
after a warmup call, time to the first sampled frame, and the Android
process's resident memory in KiB at that frame. `ART2V-PIXEL-PASS` marks a
successful comparison.

## LowBlocks game fixture

Use the published [LowBlocks release APK](https://github.com/Promastergame/tinyapk-lab/blob/5bf0b0817b9e4119cc148b3c300223ea3f4f560d/Tetris/build/LowBlocks-release.apk)
from TinyAPK Lab. The fixture builder pins its SHA-256. Both test APKs use
the game's silent fallback when audio JNI is unavailable, a fixed piece seed,
and input-driven `View.onDraw` calls into the published drawing code. This
keeps the frame checkpoints repeatable on Vinix's WS renderer. The translated
APK runs the game's `bit(SII)Z` piece-mask method as V.

```sh
v -prod -cc cc -o /tmp/lowblocks-fixture tests/art2v/lowblocks_fixture.v
/tmp/lowblocks-fixture /tmp/lowblocks-apks ./LowBlocks-release.apk /tmp/art2v \
  /path/to/build-tools/35.0.0 /path/to/smali-jars /path/to/java
v -prod -path 'tests/art2v|@vlib|@vmodules' -gc none -os linux -arch arm64 \
  -cc aarch64-linux-musl-gcc -cflags '-static -Wl,-z,max-page-size=16384' \
  -o /tmp/lowblocks-guest tests/art2v/lowblocks_guest.v
```

Run `lowblocks-guest /usr/bin/run-android /path/to/apks` on ARM64 Vinix,
or install it as the test guest's `/sbin/init` with the APKs under
`/opt/art2v`. Each pair captures the menu, taps to start, swipes downward,
and compares the three 360×640 frames byte for byte. The guest prints
first-frame latency, RSS, and PNGs for the first pair.
