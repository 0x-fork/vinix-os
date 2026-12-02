# art2v fixture on Vinix ARM64

The signed original and translated APKs ran through the same native Android
launcher in a fresh QEMU/HVF Vinix guest. Five paired launches alternated
order. All ten 256×192 WS frames matched byte for byte. The guest confirmed
that both processes mapped ART and that the translated process mapped the
generated AArch64 library.

| Median of five launches | Original APK | Translated APK |
| --- | ---: | ---: |
| 8,388,608-iteration integer loop after warmup | 49.95 ms | 24.44 ms |
| Launch to first sampled frame | 1.964 s | 2.226 s |
| Resident memory at that frame | 113,536 KiB | 113,504 KiB |

The translated loop ran 2.04× as fast in this fixture. The 32 KiB difference
in median RSS is within the variation across runs. This benchmark did not
establish a RAM saving or a startup improvement.

Frame SHA-256 is
`937c246fda54e1a6b27d8f0e7c476a6e38756fa3ad03480a8af3252a7927cc9b`.

The V tests, APK signing and 16 KiB ZIP alignment checks passed. Host checks
also compared the APK manifest bytes and inspected the generated AArch64 ELF
for its JNI export, 16 KiB load segment alignment, and lack of dynamic
dependencies.

The translation worktree was based on
`c341a4805931e08c65b278b3768600eadca3b236`. The retained guest inputs came
from `maps-current-20261121-r152-account`. The qualification archive contains
the source and runtime checksums, kernel, signed APKs, generated V and ELF,
benchmark binary, and both serial logs.

Archive
`/Users/alex/.local/state/vinix/android/art2v-20261203/art2v-qualification.tar.gz`

SHA-256
`7a5782ad74a0f1ecf51f9e3408a3443f06a3937d47d71944b9c33cdbbd5ae9f3`
