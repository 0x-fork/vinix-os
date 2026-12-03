# LowBlocks on Vinix ARM64

The published [LowBlocks release APK](https://github.com/Promastergame/tinyapk-lab/blob/5bf0b0817b9e4119cc148b3c300223ea3f4f560d/Tetris/build/LowBlocks-release.apk)
has SHA-256 `7074ffa7f9dd238019db3e833018c8bc2a01e7a1bcec9d8e413a066f79199bf9`.
art2v translated its `bit(SII)Z` method to V and built an AArch64 JNI
library with V `-prod` and GCC `-O3`. The APK's own drawing and collision
checks call this method to test cells in a piece mask.

On the retained native Android runtime, the published APK stopped in
`onCreate` at the missing `AudioTrack.native_constructor` JNI binding.
Routing that failure to the existing silent fallback exposed a second
missing binding, `SurfaceView.native_createSnapshot`, in the Java
`SurfaceHolder.lockCanvas()` drawing path.

For the paired gameplay test, both APKs used the same silent fallback,
fixed piece seed, and fixed start prompt. The test feeds the published
drawing body the WS canvas and laid-out viewport from `View.onDraw`.
Input drives redraws so gravity and the blinking prompt cannot change
checkpoints between runs. The game logic, drawing commands, and assets
came from the release APK.

All 15 paired comparisons across five alternating-order launches matched
byte for byte at 360×640. The checkpoints were the menu, the board after
tapping to start, and the board after a downward swipe. The swipe dropped
the first piece and changed the score to 20. Both variants mapped ART and
the translated variant mapped the generated native library.

| Median of five launches | Interpreted fixture | Translated fixture |
| --- | ---: | ---: |
| Launch to first sampled frame | 840.56 ms | 892.88 ms |
| Resident memory at that frame | 110,144 KiB | 110,208 KiB |

The run showed no startup or memory improvement. It did not measure
frame rate or isolate the execution time of the piece-mask method.

| Checkpoint | WS pixel SHA-256 |
| --- | --- |
| Menu | `6d2cbd32788712ac9542ad592d6addbaf0164bdb90dabe601d290bd581d6283f` |
| Started | `4324c36f69f9db8a3fa6eb9d5f4b77d82b54639615d927c903bc07bc92eea14a` |
| After swipe | `e7baa406e547b4bdc03393def985e71b5b9014a8ba2b8105a3bca30e7ec80f8d` |

The Vinix worktree was based on `45045ce268b177640925b4c6acc49e9530f99306`.
The archive records exact test sources and the retained kernel and runtime
references. It includes the published APK and its translated build, the
controlled pair, screenshots, serial logs, the generated V and ELF, and
their checksums.

Archive
`/Users/alex/.local/state/vinix/android/art2v-20261203/blockinger/lowblocks-qualification.tar.gz`

SHA-256
`8b19e742bf43e8cc551073e3a8b5f76e31e1e99c3eb46e90330592851bc99840`
