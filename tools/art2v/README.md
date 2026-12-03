# art2v

art2v compiles selected methods in an Android APK to V ahead of time. It
replaces each selected DEX body with a JNI declaration and builds the
generated V as an AArch64 shared library. Vinix's existing ART and Android
Translation Layer run the rest of the app, including activity lifecycle,
resources, rendering, and input.

## Build and run

Install Java, smali and baksmali 2.5.2 with their dependencies, Info-ZIP
`zip`, Android SDK Build Tools 35 or later, V, and
`aarch64-linux-musl-gcc`. Run the following from the Vinix checkout.

```sh
v -prod -path 'build-support/android|@vlib|@vmodules' -cc cc -o /tmp/art2v tools/art2v
export ART2V_SMALI=/path/to/smali-jars
export ART2V_ZIPALIGN=/path/to/build-tools/35.0.0/zipalign
/tmp/art2v translate app.apk /tmp/app-art2v 'Lexample/Work;->mix(II)I'
/tmp/art2v build app.apk /tmp/app-art2v
apksigner sign --ks app.jks --out app-art2v.apk /tmp/app-art2v/translated-unsigned.apk
apksigner verify app-art2v.apk
```

Supply one or more quoted DEX method identifiers. The output directory
contains `translated.v`, the modified DEX files, and a translation manifest.
The build step checks the original APK's SHA-256, compiles the generated V
with `-prod` and the cross-compiler with `-O3`, then copies the modified DEX
and native library into a new archive aligned for 16 KiB pages. It leaves
the original APK intact. Use the original signing key if the translated APK
must keep the app's signing identity.

`ART2V_JAVA`, `ART2V_V`, and `ART2V_CC` override the default executables.
`ART2V_ZIPALIGN` defaults to `zipalign` on PATH.

On ARM64 Vinix with the native Android runtime installed, open the signed APK
through the normal Android launcher or run it from a terminal.

```sh
VINIX_SURFACE_PATH=/tmp/app-art2v.surface run-android ./app-art2v.apk
```

## Supported code

art2v accepts standalone APKs without existing native libraries and
translates explicitly selected static methods with up to 16 parameters and
64 DEX registers. Parameters and results can be `boolean`, `byte`,
`short`, `char`, or `int`. It handles integer
constants, moves, wrapping arithmetic, bit operations, shifts, narrow
conversions, conditional branches, and loops. Methods that contain calls,
objects, fields, arrays, division, exception handlers, or switches are
rejected when selected. Use methods with enough compute per call to justify
crossing JNI. The app still pays the memory cost of starting ART and ATL.

The bytecode and ABI follow the [Android DEX format](https://source.android.com/docs/core/runtime/dex-format),
[Dalvik instruction reference](https://source.android.com/docs/core/runtime/dalvik-bytecode),
and [JNI specification](https://docs.oracle.com/en/java/javase/17/docs/specs/jni/).

The [pixel and benchmark fixture](../../tests/art2v/README.md) builds both
APK variants and compares them through Vinix's native Android runtime.
