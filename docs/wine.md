# Wine on Vinix

Vinix can build and run 64-bit Windows applications through Wine on amd64.
The port includes Wine's X11 driver, FreeType/fontconfig integration, and a
small end-to-end test executable.

Build Wine into the amd64 image with:

```sh
PKGS_TO_INSTALL='wine' make all
```

After booting Vinix, verify the complete path from the PE loader through the
Win32 console APIs with:

```sh
wine-smoke
```

Run another 64-bit Windows executable with `wine program.exe`. GUI programs
need Xorg running and `DISPLAY` set, in the same way as native X11 programs.

This native port is Win64-only and does not run 32-bit Windows binaries.

## AArch64 through x86 translation

The AArch64 image can run the Alpine x86-64 and i386 Wine builds through QEMU
user-mode translation. Build the optional layer before assembling the userland
or desktop image:

```sh
./scripts/build-x86-translation-aarch64.sh
./scripts/build-userland-aarch64.sh
# Or rebuild the desktop image directly; it also discovers the staging layer.
./scripts/build-desktop-aarch64.sh
```

The layer keeps every x86-64 library under
`/usr/libexec/vinix-x86_64/root`; it never mixes guest libraries with Vinix's
native AArch64 `/usr/lib`. Inside Vinix, verify instruction translation, Linux
syscalls, the x86-64 musl loader, and Wine with:

```sh
/root/x86-translation-smoke.sh
wine-smoke
wine-smoke32
```

Open **Wine Calculator** or **Wine Notepad** from the Vinix desktop to run the
bundled Win64 applications as normal Vinix windows. Each private Xvfb display
is composited inside its window, so the wallpaper, taskbar, native applications,
window controls and switching all remain available; Xorg no longer replaces
the whole screen with a black root window. Pointer and keyboard events are
scoped to the corresponding Wine window and forwarded through XTEST.

The terminal commands `calculator` and `notepad` still start their direct X11
forms when an ordinary `DISPLAY` is already available. Other Win64 PE files
run with `wine64 program.exe`. A generic x86-64 Linux ELF can be launched with
`run-x86-64 program [arguments...]`; PE32 programs use `wine32 program.exe`.

### Microsoft Word 2013 x64

Word 2013 is the earliest desktop Word release after Office 2010. Its media is
proprietary and is not stored in this repository. Use licensed x64 MSI media;
the tested volume image is
`SW_DVD5_Office_Professional_Plus_2013_64Bit_English_MLF_X18-55297.ISO`
(SHA-1 `774120f3a5f36b65545864d2a40b927f13b19a94`). Mount or extract the
image, then stage its root directory:

```sh
VINIX_WORD2013_MEDIA=/path/to/word-2013-disc ./scripts/build-x86-translation-aarch64.sh
./scripts/build-desktop-aarch64.sh --compact-initramfs --with-x86-translation
```

Open **Microsoft Word 2013** on the Vinix desktop. On first launch it opens the
staged x64 installer inside the same private Xvfb-backed Vinix window; after
setup closes, launch it again to run Word. The terminal equivalents are:

```sh
word2013-setup /path/to/office-disc/setup.exe
word2013
```

The launcher also recognizes the retail `Office/setup64.exe` layout, but that
edition installs through Click-to-Run/App-V. Prefer the MSI image on Wine so
setup does not depend on the Windows App-V publication service.

Word is isolated in `/root/.wine-word2013-x86_64`. To embed an existing,
licensed installation, pass the prefix directory as `VINIX_WORD2013_PREFIX`
when rebuilding the translation layer. The builder and launcher both verify
that the installed `WINWORD.EXE` is the x86-64 edition.

With no explicit arguments, `word2013` uses Word's supported `/a` startup mode
to skip Office add-ins and global templates that depend on unavailable Windows
services. Pass an explicit Word argument (for example, `/safe`) to override it.

`--with-x86-translation` explicitly includes the previously built Wine layer
in a compact desktop image. This combination keeps the matching X11/Mesa
closure used by the embedded window while avoiding unrelated large runtimes.

An image containing the complete Word prefix is loaded into the RAM-backed
root filesystem and needs substantially more memory than the ordinary desktop
image. Allocate 32 GiB when booting the tested configuration:

```sh
VINIX_QEMU_MEM=32768 ./scripts/run-desktop-aarch64.sh --no-build
```

The compatibility layer does not activate Office. Use a properly licensed
installation and complete Microsoft's normal activation flow. An expired
trial can still demonstrate startup and rendering, but Word disables document
editing in that state.

![Microsoft Word 2013 x64 running through Wine and x86-64 translation in a native Vinix window](screenshots/wine-word2013-x64-aarch64.png)

### Microsoft Word 2010 x64

Office 2010 media is proprietary and is not stored in this repository. Use the
64-bit MSI-based edition: [Microsoft's Office 2010 installation
instructions](https://support.microsoft.com/en-gb/office/install-office-2010-1b8f3c9b-bdd2-4a4f-8c88-aa756546529d)
put its installer in the disc's `x64` directory, not at the default 32-bit
entry point in the disc root. Office 2010 is out of support, so keep this setup
isolated and do not use it for untrusted documents. Stage a mounted or extracted
licensed disc while building the translation layer:

```sh
VINIX_OFFICE2010_MEDIA=/path/to/office-disc ./scripts/build-x86-translation-aarch64.sh
./scripts/build-desktop-aarch64.sh
```

Open **Microsoft Word 2010** on the Vinix desktop. On first launch it opens the
staged x64 installer in a private Xvfb-backed Vinix window; after setup closes,
launch it again to run Word. The same workflow is available from an existing
X11 session:

```sh
office2010-setup /path/to/x64/setup.exe
word2010
```

Office is isolated in `/root/.wine-office2010-x86_64`. To embed an already
installed, licensed prefix in a rebuilt image, pass its path as
`VINIX_OFFICE2010_PREFIX` when rebuilding the translation layer. The desktop
launcher verifies that `Office14/WINWORD.EXE` exists before starting Word.

![Win64 calculator running through Wine and x86-64 translation on Vinix AArch64](screenshots/wine-calculator-aarch64.png)

![Win64 Calculator and Notepad running together in Vinix windows](screenshots/wine-calculator-notepad-aarch64.png)

Use `./scripts/build-x86-translation-aarch64.sh --translator-only` for the small Linux
translation layer without Wine. The Wine bundle is much larger because it
includes a complete private x86-64 graphics and multimedia dependency closure.
Use `wine-smoke32` to check the separate i386 Linux and Wine32 path. The
static i386 Wine preloader runs directly under QEMU, while standalone
dynamic i386 programs such as `wineserver32` use the private musl loader.
A separate translator is necessary because QEMU x86-64 user
mode cannot follow Wine's in-process switch into 32-bit compatibility mode.
Office 2010 still requires x64 media because that launcher intentionally
validates and isolates the 64-bit edition.

### Signed Wine runtime qualification

The fixture boots an isolated AArch64 Vinix guest with no network device and
an authenticated local Xvfb display. It calls the shipped `wine-smoke` and
`wine-smoke32` scripts, which run the repository's Windows console test
through the actual Wine launchers. Each workload has 75 seconds. A passing
run requires both success messages and a guest-initiated shutdown.

```sh
v -cc clang -path '@vlib|@vmodules|tests/hardware-platform' \
  -o /tmp/vinix-signed-wine-runtime tests/wine/signed-runtime.v
/tmp/vinix-signed-wine-runtime KERNEL MINIROOTFS X11_STAGE WINE_STAGE /tmp/new-wine-run
```

On the pinned `14021c7db` kernel, the retained 238-APK signed stage passed
the Win64 smoke. The i386 musl loader refused the static Wine preloader.
Revision `e0510a138` corrected the preloader dispatch. The default stage
rebuilt from the retained signed cache, reproduced the package selections
and translator receipt, and passed the Win64 smoke again.

The i386 trace reached Wine's loader, Wineboot and `services.exe` through
the corrected launchers. During startup QEMU reported a target `SIGSEGV`
with fault address `0x28`. The separate replay with direct serial output
stalled before the PE32 console program printed its marker or the fixture
started the server drain. The fixture recorded the 75-second timeout and
powered off the guest. PE32 application execution remains unqualified on
these pinned inputs. Set `VINIX_WINE_SMOKE_TRACE32=1` to replay the
diagnostic path with i386 syscall tracing and separate console and
server-drain steps.

The verified source, kernel and minirootfs, guest programs, build logs and
serial traces are archived at
`~/.local/state/vinix/section18-signed-wine-runtime.PiYsHD/wine-runtime-qualification.tar.gz`.
Its SHA-256 is `8ea9f3194ce606f7f3361ee8264d46aba42b0e690bfc91e6f20b328a7361b76a`.
The rebuilt stage and package cache remain alongside the archive under the
verified `wine-stage.inventory.json` with SHA-256
`cf0ac9e6c33d840117fb558e7c2ebfffd7321750ef3f3f5fd6cffd8b9f4dafe1`.
