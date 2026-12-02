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
v -prod -gc none -os linux -arch arm64 -cc aarch64-linux-musl-gcc \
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
