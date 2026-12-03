# Alpine userland provenance

## Base minirootfs

Both userland builders stage `/usr/share/vinix/provenance/alpine-minirootfs.json`
from the pinned Alpine minirootfs archive. The receipt records the archive name,
SHA-256 and public download URL, plus the installed database's package names,
versions, architectures, declared licenses and available aports origins and
commits. It inventories the original archive's regular files by path and SHA-256.
The existing builders compare the archive to their SHA-256 pin before extraction,
and the recorder checks the pin before and after reading the archive.
[Alpine AArch64 archives](https://dl-cdn.alpinelinux.org/alpine/v3.21/releases/aarch64/) · [Alpine x86-64 archives](https://dl-cdn.alpinelinux.org/alpine/v3.21/releases/x86_64/)

The ISO manifest's `alpine_minirootfs` field binds the receipt by SHA-256.
Its `matching_files` contains regular files whose paths and contents still
match the base archive. The package list describes the original input and
can include files or packages that later stages omit or replace. Links,
the rebuilt musl loader and regenerated account files can fall outside the
matches. The compact AArch64 desktop takes the receipt from the same base
archive as BusyBox. A fresh AArch64 userland build adds the receipt to the
cached base archive. Verification of earlier releases uses their existing
manifest format with the field omitted.

### Nested desktop disk

The AArch64 nested desktop builder publishes a raw FAT image. The initramfs at
`/boot/initramfs.tar` on that disk includes the same
`/usr/share/vinix/provenance/alpine-minirootfs.json` receipt. The builder records
the receipt from the exact private archive copy it extracts. The default pin
accepts a relocated or renamed copy of Alpine 3.21.7. For another named Alpine
AArch64 minirootfs archive, set `VINIX_ALPINE_MINIROOTFS` and `ALPINE_SHA256`.
`VINIX_ALPINE_MINIROOTFS_REPOSITORY` can supply its public repository URL through
the branch, such as `https://dl-cdn.alpinelinux.org/alpine/v3.21`.

The readback fixture builds the real disk from the archive, compares the
initramfs receipt with a fresh capture, and checks the matched Alpine files.

```sh
v -cc clang -path '@vlib|@vmodules|build-support' \
  run tests/qemu-nested/provenance.v ALPINE_ARCHIVE SHA256 NEW_STATE
```

## Oh My Zsh source and license

Both base userland builders verify the pinned Oh My Zsh archive before
extracting a private copy. The resulting receipt at
`/usr/share/vinix/provenance/oh-my-zsh.json` records the upstream commit,
canonical archive URL, archive SHA-256, and hashes of the startup script
and original MIT license. The runtime tree retains its own license and
bundled plugin notices. A public copy of the top-level notice is installed
at `/usr/share/licenses/oh-my-zsh/LICENSE.txt`.

Keep `oh-my-zsh-COMMIT.tar.gz` in the userland download cache for an offline
build. `OH_MY_ZSH_REF` and `OH_MY_ZSH_SHA256` select a reviewed upstream
revision. `OH_MY_ZSH_URL` may supply a mirror for the same pinned archive.
That setting changes the download source only. The staged receipt records
the canonical URL and remains identical across mirrors and architectures.

The desktop builders include the receipt and notice with the optional Oh My
Zsh component. When a receipt is present, the ISO manifest requires matching
bytes for the startup script, source license and public notice, and records
the result as `image.oh_my_zsh`. Historical images with the original shell
tree and no receipt remain verifiable.

### Oh My Zsh source qualification

Revision `d510d66a5` passed production AArch64 base userland and x86-64
Alpine-only archive builds using the retained inputs. AArch64 used the
Alpine allocator and x86-64 included the prebuilt development toolchain.
Both output archives contained a byte-identical receipt and the original
startup script and MIT notice. Two native image-manifest test files passed.

Separate cold and offline warm staging produced the same receipt. A damaged
cached archive preserved both the previous stage and the cache bytes. The
production manifest command recorded and verified unbooted fixtures built
from both production archive excerpts, refused an altered public license
notice, and verified the earlier X.Org fixture manifests. Both desktop
selector scripts passed syntax checks. Full desktop assembly and boot remain
open for this change.

The pinned source archive, production archive excerpts and checksums, build
logs, fixture images and manifests are in
`~/.local/state/vinix/section18-oh-my-zsh-source.IdS9Zw/oh-my-zsh-source.tar.gz`.
A fresh restoration matched the sealed inventory and both restored fixture
manifests verified. The archive SHA-256 is
`36549031c6739637d444266fb218efe2ea70cda899ae7ce34e7864b33ea3c801`.

## Alpine APK closures

The AArch64 and amd64 userland builders record the APK closures they resolve
from Alpine for the toolchain and command-line utilities. The receipts contain
each selected package's version, architecture, repository, archive SHA-256,
declared license, and Alpine recipe and commit when present. They also record
the path and SHA-256 of each regular file in the APK.

| Closure | Packages requested | Receipt under `/usr/share/vinix/provenance` | Image manifest field |
| --- | --- | --- | --- |
| AArch64 toolchain | `build-base vim btop` | `alpine-toolchain.json` | `alpine_toolchain` |
| amd64 toolchain | `build-base` | `alpine-toolchain.json` | `alpine_toolchain` |
| AArch64 developer tools | Native development overlay | `alpine-developer-tools.json` | `alpine_developer_tools` |
| AArch64 utilities | `zsh vim btop` | `alpine-utilities.json` | `alpine_utilities` |
| amd64 utilities | `zsh vim btop libuuid` | `alpine-utilities.json` | `alpine_utilities` |
| Network tools on both architectures | Alpine package and network clients, certificates, PAM OpenSSH server and XBPS | `alpine-network.json` | `alpine_network` |

AArch64's compact desktop takes the toolchain receipt from `alpine-devtools.tar`
and the utilities receipt from the same sysroot as Zsh. The full AArch64
desktop takes both through the full userland and can take the devtools archive
as a fallback for GCC. The amd64 desktop builds its userland with the toolchain
enabled. The userland builders emit the toolchain receipt when
`VINIX_ALPINE_DEVTOOLS=1`.

Rebuild the cached AArch64 userland with
`./scripts/build-userland-aarch64.sh` to add both receipts to the default
release inputs. Older build caches and published manifests still work. The
manifest includes a field for each receipt present in the finished image.

The image verifier recomputes each receipt's digest and reports regular
files whose paths and SHA-256 match the final boot archive. The same package
can occur in both closures. The paths omitted from a match list include files
trimmed for image size, files replaced by overlays or the rebuilt musl loader,
and paths stored as links. Additional layer builders still need upstream
signature verification. [Verify the ISO and its inventory](release-management.md#verify-an-image-and-its-inventory)

### Authenticate the network tools layer

`scripts/build-network-tools-aarch64.sh` and `scripts/build-network-tools-amd64.sh`
verify the `main` and `community` indexes against the pinned Alpine release
key for the target architecture. Each selected APK must match its signed
index identity, verify its RSA signature and pass its payload SHA-256 check.
The builders authenticate the complete closure before extracting any package.
The receipt records the exact copies used for the verification. Authentication
failure preserves the existing stage and package list.

The builders can replay from their signed download cache with the mirror
offline. If verification rejects a cached archive, remove that file from the
layer's `downloads` directory and rerun the build to fetch it again. To
refresh the package selection, remove both `main_APKINDEX.tar.gz` and
`community_APKINDEX.tar.gz` before rebuilding. The builders ignore legacy
unpacked indexes.
[Official Alpine 3.21 public keys](https://github.com/alpinelinux/aports/tree/3.21-stable/main/alpine-keys)

### Check a signed repository index offline

Run the host preflight against a saved Alpine APK v2 index. Supply the public
key under its published filename, with the SHA-256 of the exact PEM bytes
from a trusted source. The verification uses only the supplied files and the
host's OpenSSL or LibreSSL command.

```sh
./build-support/run-v-tool.sh build-support/alpine-provenance.v verify-index \
  main_APKINDEX.tar.gz "$alpine_key_path" "$alpine_key_sha256" > main-index-receipt.json
```

The preflight requires one signature and one signed gzip member. It verifies
RSA or RSA256 over the original compressed member and checks the embedded key
filename against the pinned key. The JSON receipt records the archive
SHA-256, signed gzip member SHA-256, signer, key SHA-256, and the byte count
and SHA-256 of the authenticated `APKINDEX` entry. For manual preflight before
resolution, compare the SHA-256 of the exact unpacked file given to
`alpine-resolve --index` against the receipt's `apkindex_sha256`. The command
exits nonzero and emits no receipt on verification failure.
[Alpine APK v2 format](https://github.com/alpinelinux/apk-tools/blob/master/doc/apk-v2.5.scd) ·
[Alpine index signing implementation](https://github.com/alpinelinux/abuild/blob/master/abuild-sign.in)

### Resolve packages from signed repository indexes

Use `--signed-index` to authenticate the saved compressed indexes and pass
their `APKINDEX` contents directly to the resolver. Repeat the option in
repository precedence order. Supply the published key filename and its
independently pinned SHA-256 for each archive.

```sh
./build-support/alpine-resolve \
  --signed-index main main_APKINDEX.tar.gz "$alpine_key_path" "$alpine_key_sha256" \
  --signed-index community community_APKINDEX.tar.gz "$alpine_key_path" "$alpine_key_sha256" \
  gcompat freetype
```

The resolver parses the authenticated archive snapshot and writes the same
tab-separated repository and APK filenames as `--index`. A signed run requires
`--signed-index` for every repository. A signature, parsing, or resolution
failure produces no manifest. Standalone `--index` continues to accept raw
unpacked indexes. The opt-in `--with-apk-identities` mode requires signed
indexes and appends each selected package's APKINDEX `Q1` identity as a third
column for `alpine-provenance verify-packages`.

Use a trusted release input record for the desired branch, architecture and
index revision. The Minecraft support builder uses signed resolution and
[authenticates each selected package](#minecraft-support-libraries). Adoption
by other layer builders remains open.

### AArch64 developer tools overlay

`scripts/build-developer-tools-aarch64.sh` stages its own Alpine v3.21
receipt. The closure covers CMake, GDB, Git, Bash, Radare2 and the other
native development tools with their resolved dependencies. Rebuild the
overlay and then the full userland to carry its receipt into a full AArch64
desktop ISO. Compact toolchain provenance continues to use `alpine_toolchain`.

The builder verifies the Alpine `main` and `community` indexes with the
pinned AArch64 key. Each selected APK must match its signed index identity,
pass control-signature verification, and match the authenticated payload
digest. Verification completes for the entire closure before extraction.
The previous stage and package list stay in place on verification failure.

A complete `downloads` cache, including both signed `APKINDEX.tar.gz`
archives, supports offline builds. If an older cache contains an unpacked
index, its contents must match the corresponding authenticated snapshot.
To refresh the indexes, remove both the signed archives and their older
unpacked counterparts from the cache. Filesystems without atomic rename
exchange can briefly have an absent stage path during publication. The
builder retains the previous outputs for rollback during that operation.

`alpine_developer_tools` identifies original APK paths that still match the
final image. It records the selected archive, recipe and declared license
even when a path has moved. For example, staging moves GNU `grep` from
`/bin/grep` to `/usr/bin/grep`, whose digest appears in the image inventory.
The overlay's Ninja command alias and the locally built smoke controller
also have independent image inventory entries.

The fixture assembles an unbooted AArch64 ISO from the entire staged overlay
and checks it with the release manifest verifier.

```sh
v -cc clang -path '@vlib|@vmodules|.|build-support' \
  run tests/iso-developer-tools-provenance IMAGE_MANIFEST \
  build-aarch64-developer-tools/staging AARCH64_KERNEL NEW_STATE_DIR
```

## X11 and legacy GLX

The X11 builder for both architectures records two sets of APK inputs under
`/usr/share/vinix/provenance`. `alpine-x11.json` describes the main and
community packages selected from Alpine 3.21 for the X11 build and client
runtime. `alpine-x11-legacy-glx.json` describes the four Alpine 3.20 APKs
selected for the legacy software GLX runtime. Each receipt keeps the exact
archive digest, declared license, available aports metadata and regular
payload file digests.

For legacy GLX the builder verifies the Alpine 3.20 main index with the
repository-pinned key for the target architecture. The four selected APKs
must match their existing SHA-256 pins. The builder checks their signatures,
control identities and payload digests before extracting files. It records
provenance from the same verified archives. A verification error stops the
build before it changes the prior stage.

The signed index is cached as `downloads/legacy-glx-main-APKINDEX.tar.gz`.
A complete signed cache supports offline preparation. An existing cache of
the four APKs needs to fetch the signed index once.

The 15 Alpine 3.21 community APKs also require a signed index for the target
architecture. The builder verifies every selected APK's control signature,
index identity and payload digest before changing the previous stage or
extracting packages into the X11 sysroot. It extracts the authenticated
payloads and records provenance from the corresponding private archive
copies. The signed index is cached as `downloads/x11-community-APKINDEX.tar.gz`.
A complete signed cache supports offline preparation. For a cache that still
contains `downloads/community_APKINDEX`, the signed version and control
identity of every selected package must agree with the earlier selection.
For the 108 Alpine 3.21 main APKs, receipt digests identify the exact
archives selected by the original build.

An image that includes these receipts reports `alpine_x11` and
`alpine_x11_legacy_glx` independently. A match requires the original regular
path and the same contents in the final boot archive. For example, when
the legacy runtime replaces the newer `libGL.so.1.2.0`, only the legacy APK
matches that path. Build-only headers, pruned files, symlinks, relocated
libraries and source-built Xorg and Vinix bridge programs may fall outside
these matches.

Rebuild the X11 layer to add the receipts to its staging directory. A compact
AArch64 or amd64 desktop build that includes this layer copies the receipts
with its files. For full AArch64 images, rebuild the userland with the rebuilt
X11 layer so the full base archive carries both receipts. Earlier images and
manifests continue to work when the fields are absent.

After building the X11 layer, run the receipt and image verifier fixture.

```sh
v -cc cc -path '@vlib|@vmodules|.|build-support|tools/accounts' \
  -o /tmp/vinix-image-manifest build-support/isoboot/imagemanifest/main.v
v -cc cc -path '@vlib|@vmodules|build-support' \
  run tests/iso-x11-provenance/main.v /tmp/vinix-image-manifest \
  aarch64 build-aarch64-x11/staging /path/to/new-state
```

Use `x86_64` and `build-amd64-x11/staging` to check amd64 staging. The
fixture embeds both receipts, `xauth` and the staged `libGL.so.1.2.0` in an
ISO and deliberately replaces `xclock` to exercise the content check.

### X.Org source archives and notices

Both production X11 entrypoints require the announced SHA-256 values for
X.Org Server 21.1.16 and the fbdev driver 0.5.1. They verify private copies of
both download archives before extracting either source tree. Each build
starts the patched Xorg, GLX-capable Xvfb, lean Xvfb and fbdev from the verified
source archives. The two Xvfb variants use separate configure results.
[X.Org Server release announcement](https://lists.x.org/archives/xorg-announce/2025-February/003585.html)
· [fbdev release announcement](https://lists.x.org/archives/xorg-announce/2024-November/003553.html)

Keep both `.tar.xz` files in the X11 build's `downloads` directory for
offline use. A checksum failure preserves the existing stage. Remove the
rejected archive from the download cache before retrying a fresh fetch.

`/usr/share/vinix/provenance/x11-sources.json` records the source URLs,
versions, archive SHA-256 values, and the two original `COPYING` paths and
digests. Desktop images that include the rebuilt X11 layer carry the receipt
and notices. The image manifest inventories those three files by exact digest
and lists both notices. Add `--require-source-provenance` to the ISO fixture
above to require and check all three files from a rebuilt X11 stage.

## Ruby runtime

The AArch64 Ruby builder stages `/usr/share/vinix/provenance/alpine-ruby.json`
from the APKs selected for Ruby, Bundler, Rake and their packaged libraries.
The receipt gives each archive's SHA-256, declared license, available aports
metadata and regular payload file digests. When the full AArch64 userland
merges the staged Ruby runtime, it carries this receipt with the layer.

The builder verifies the signed Alpine 3.21 `main` and `community` indexes
and every APK in its curated 17-package selection before extracting payloads.
Selection keeps the listed package order and checks `main` first. The build
publishes the new stage and package list only after verification and staging
complete. A signed cache can rebuild offline. To recover from a rejected
cached input, remove that archive from the Ruby build's `downloads` directory
and rerun the builder. To refresh the indexes, remove `main_APKINDEX.tar.gz`
and `community_APKINDEX.tar.gz` together before rebuilding.

The ISO manifest's optional `alpine_ruby` field binds the receipt by SHA-256.
It reports regular files whose final path and contents match the source APK.
Rebuild the Ruby stage with `./scripts/build-ruby-aarch64.sh` before rebuilding
the full userland to add the receipt. Earlier manifests and images with no
Ruby receipt continue to verify.

```sh
v -cc cc -path '@vlib|@vmodules|.|build-support|tools/accounts' \
  -o /tmp/vinix-image-manifest build-support/isoboot/imagemanifest/main.v
v -cc cc -path '@vlib|@vmodules|build-support' \
  run tests/iso-ruby-provenance/main.v /tmp/vinix-image-manifest \
  build-aarch64-ruby/staging /path/to/new-state
```

The fixture checks the staged Ruby and Rake files against their APK entries,
then replaces Rake in a small ISO and verifies the final match list.

## Go toolchain

The AArch64 Go builder stages `/usr/share/vinix/provenance/alpine-go.json`
from the selected Go compiler, standard library and dependency APKs. The
receipt records archive hashes, declared licenses, available aports metadata
and regular payload file digests. The full AArch64 userland carries the receipt
when it merges the Go stage.

The builder verifies the `main` and `community` indexes with the pinned
AArch64 Alpine 3.21 release key. Every selected APK must match its signed-index
identity and pass RSA signature and payload SHA-256 checks before extraction.
The builder uses those same private archive copies for provenance, then
publishes the complete stage and package list. Authentication and publication
refusals preserve the prior stage and package list.

The signed archives in `build-aarch64-go/downloads` support rebuilding with the
mirror offline. Refresh the index cache by removing both `*_APKINDEX.tar.gz`
files before rebuilding. If an APK fails verification, remove the rejected
archive from `downloads` before rebuilding to fetch a replacement.

The ISO manifest's optional `alpine_go` field binds the receipt and lists
regular paths whose final bytes match their source APK. Rebuild the Go stage
before rebuilding the full userland to include the receipt. Earlier manifests
continue to verify.

```sh
v -cc cc -path '@vlib|@vmodules|.|build-support|tools/accounts' \
  -o /tmp/vinix-image-manifest build-support/isoboot/imagemanifest/main.v
v -cc cc -path '@vlib|@vmodules|build-support' \
  run tests/iso-go-provenance/main.v /tmp/vinix-image-manifest \
  build-aarch64-go/staging /path/to/new-state
```

The fixture checks the staged `go` and `gofmt` binaries against their APK,
then replaces `gofmt` in a small ISO and checks the final match list.

## OpenJDK runtime and toolchain

The AArch64 Java builder stages `/usr/share/vinix/provenance/alpine-java.json`
from the selected OpenJDK SDK, runtime and dependency APKs. The receipt records
archive SHA-256 digests, declared licenses, available Alpine aports metadata
and the digests of regular files in each APK. Rebuild the Java stage before
building the full AArch64 userland to carry the receipt with OpenJDK.

The builder verifies both signed Alpine 3.24 repository indexes with the
pinned AArch64 release key. Each APK must match its signed index identity,
carry a valid control signature, and match the authenticated payload hash
before extraction begins. The staged runtime includes the generated Java
trust store and provenance receipt. The publisher restores the previous
package list if replacing the stage fails. A verified download cache supports
offline rebuilding. If a cached input is rejected, replace the damaged
artifact in `downloads` before retrying.
[Alpine 3.24 AArch64 release key](https://raw.githubusercontent.com/alpinelinux/aports/3.24-stable/main/alpine-keys/alpine-devel%40lists.alpinelinux.org-616ae350.rsa.pub)

The optional `alpine_java` field in the ISO manifest binds the receipt by
SHA-256. Its match lists require the original regular path and bytes from the
APK. The staging step generates the Java trust store and command aliases.
Earlier images and their recorded manifests continue to verify.

```sh
v -cc cc -path '@vlib|@vmodules|.|build-support|tools/accounts' \
  -o /tmp/vinix-image-manifest build-support/isoboot/imagemanifest/main.v
v -cc cc -path '@vlib|@vmodules|build-support' \
  run tests/iso-java-provenance/main.v /tmp/vinix-image-manifest \
  build-aarch64-java/staging /path/to/new-state
```

The fixture checks the staged `java` and `javac` binaries against their APKs,
then replaces `javac` in a small ISO and checks the final match list. It also
verifies an ISO carrying the old inventory format.

## Firefox ESR runtime

Both staging entry points use the checked-in Alpine RSA key for their
architecture to verify the compressed `main` and `community` indexes. Each
selected APK must match the control digest in the signed index, pass its
control signature check and match its declared payload SHA-256. The complete
selection is verified before any package files are extracted.

Warm and offline builds reverify the signed index archives and APKs in
`downloads/` and rebuild from those inputs. Extracted legacy indexes and the
old staging cache key are ignored. A failed build preserves the prior stage,
package list and download cache. The default branch remains `v3.22` for its
musl Firefox build. `ALPINE_BRANCH` can select another branch with packages
compatible with Vinix and signatures from the pinned keys.

The Firefox staging scripts for AArch64 and x86-64 record the selected browser,
GTK, font, TLS and other dependency APKs in
`/usr/share/vinix/provenance/alpine-firefox.json`. The receipt includes each
archive's SHA-256, declared license, available Alpine aports metadata and
regular payload file digests.

The ISO manifest's optional `alpine_firefox` field binds the receipt by SHA-256
and lists APK payload files whose regular paths and bytes still match the
finished boot archive. Later overlays can replace dependencies, and Vinix's
Firefox preferences and policy are staged separately. Images with older
Firefox layers can still verify without a receipt.

Rebuild the Firefox layer and select `--with-firefox` to include the receipt
in the desktop image. When the full AArch64 desktop takes Firefox from an
existing base archive, rebuild that userland with `VINIX_WITH_FIREFOX=1`
after rebuilding the layer.

```sh
v -cc clang -path '@vlib|@vmodules|.|build-support|tools/accounts' \
  -o /tmp/vinix-image-manifest build-support/isoboot/imagemanifest/main.v
v -cc clang -path '@vlib|@vmodules|build-support' \
  run tests/iso-firefox-provenance /tmp/vinix-image-manifest \
  aarch64 build-aarch64-firefox/staging /path/to/new-state
```

Use `x86_64` and `build-amd64-firefox/staging` for x86-64. The fixture
compares the staged Firefox executable and application configuration to
the APK, then verifies an ISO with a replacement configuration.

## Python runtime

The shared Python stage records the Alpine APKs selected for CPython,
its standard library and the libraries staged alongside it. The receipt at
`/usr/share/vinix/provenance/alpine-python.json` gives each archive's digest,
declared license, available Alpine recipe metadata and regular file digests.
Both production builders authenticate the Alpine 3.21 `main` and
`community` indexes using the repository-pinned key for their architecture.
All 15 selected APK controls must match the authenticated index and pass
RSA signature verification. Each compressed payload must also match the
SHA-256 in its authenticated control metadata before extraction begins.
[Alpine 3.21 keyring recipe](https://github.com/alpinelinux/aports/blob/3.21-stable/main/alpine-keys/APKBUILD)

The builders retain the signed index archives and selected APKs in
`downloads`, with the repository and APK names in `resolved-packages.txt`.
A complete signed cache supports offline builds and is verified again on
each run. The first build with only the old unpacked indexes must fetch
the signed index archives. A failed verification keeps the prior stage
and cached files in place. The native V smoke controller is still built
against the target musl SDK.

The optional `alpine_python` image manifest field binds the receipt and
lists files that still match an APK at the original path. The unversioned
interpreter aliases and the generated V smoke controller have separate
origins. Rebuild the stage before using `--with-python` on either desktop
builder. Rebuild the full AArch64 userland too when the desktop gets Python
from the base archive. Earlier inventories still verify with the field
absent.

```sh
v -cc cc -path '@vlib|@vmodules|.|build-support|tools/accounts' \
  -o /tmp/vinix-image-manifest build-support/isoboot/imagemanifest/main.v
v -cc cc -path '@vlib|@vmodules|build-support' \
  run tests/iso-python-provenance /tmp/vinix-image-manifest \
  aarch64 build-aarch64-python/staging /path/to/new-state
```

Use `x86_64` and `build-amd64-python/staging` for x86-64. The fixture checks
the ELF architecture and hashes of the staged interpreter and its library,
then builds an ISO with the interpreter and a deliberately replaced library.
It verifies the matching-file list and repeats capture to check identical
manifest output.

## Chromium runtime

The AArch64 Chromium builder records every selected Alpine APK, including
Chromium, SwiftShader and the runtime dependencies, in
`/usr/share/vinix/provenance/alpine-chromium.json`. It keeps the selection in
`packages` beside the download directory for receipt replay. The ISO
manifest's optional `alpine_chromium` field records the receipt SHA-256 and
lists the installed regular files whose paths and bytes match the archives.
The desktop builder rewrites the browser's ELF interpreter and copies its
private libraries to a separate directory. The rewritten executable and
relocated library paths fall outside the byte matches. The Vinix launcher
and policy have separate origins. Earlier image inventories still verify.

The builder authenticates both Alpine indexes against the pinned AArch64
key. It binds each selected APK to the signed index and verifies the APK's
signature and payload digest before extracting any files. Each invocation
rebuilds from these verified inputs and publishes the new stage with the
package list. Failed verification or staging preserves the previous stage.

The signed indexes are cached under branch-specific names in `downloads`.
The builder can migrate an earlier cache offline when its signed archive
contains exactly the earlier unpacked index for that branch. A complete
signed cache supports subsequent offline builds. A cache with only unpacked
indexes needs a one-time fetch of the signed indexes.

Rebuild the layer with `./scripts/build-chromium-aarch64.sh` and pass
`--with-chromium` to the AArch64 desktop builder to include the receipt.

```sh
v -cc clang -path '@vlib|@vmodules|.|build-support|tools/accounts' \
  -o /tmp/vinix-image-manifest build-support/isoboot/imagemanifest/main.v
v -cc clang -path '@vlib|@vmodules|build-support' \
  run tests/iso-chromium-provenance /tmp/vinix-image-manifest \
  build-aarch64-chromium/staging /path/to/new-state
```

The fixture verifies the executable and resource pack against their staged
APK receipt, then applies the desktop interpreter rewrite in a test ISO.
The manifest inventories the patched executable and matches the resource
pack to its APK.

## LibreOffice runtime

The AArch64 LibreOffice staging script records the selected Writer, Calc,
GTK plugin, fonts and dependency APKs in
`/usr/share/vinix/provenance/alpine-libreoffice.json`. The `packages`
selection and downloaded APKs can reproduce the receipt. The optional
`alpine_libreoffice` field in the ISO manifest records package hashes,
declared licenses and installed files that match the original paths and
bytes. The desktop merges LibreOffice before the shared X11 and Firefox layers,
so a later package can replace a shared dependency. The manifest inventories
the final file and omits the old package's match for that path.

The builder authenticates the Alpine `main` and `community` indexes with
the pinned AArch64 key. Each selected APK must match its signed index
identity, pass RSA control-signature verification, and match the payload
digest in the authenticated control metadata. The builder verifies the
complete selection before extraction and retains the previous stage and
package list if verification fails.

On filesystems without atomic rename exchange, such as HFS+, LibreOffice
moves the previous paths into its private build directory before publishing
their replacements. Those paths can be briefly absent during publication.
The builder restores the prior paths on a publication failure and retains
the private build directory for recovery if it cannot finish that rollback.

A complete signed cache rebuilds offline. The signed indexes use
`downloads/<branch>_main_APKINDEX.tar.gz` and
`downloads/<branch>_community_APKINDEX.tar.gz`, with `/` and `:` in the branch
name written as underscores. Older builds used shared signed archives and
unpacked indexes named for the branch. The builder checks that the signed
content matches the unpacked index when migrating an older cache. To refresh
the indexes, remove the branch's cached signed and unpacked indexes together.

Rebuild the runtime with `./scripts/build-libreoffice-aarch64.sh` and pass
`--with-libreoffice` to the AArch64 desktop builder to include the receipt.

```sh
v -cc clang -path '@vlib|@vmodules|.|build-support|tools/accounts' \
  -o /tmp/vinix-image-manifest build-support/isoboot/imagemanifest/main.v
v -cc clang -path '@vlib|@vmodules|build-support' \
  run tests/iso-libreoffice-provenance /tmp/vinix-image-manifest \
  build-aarch64-libreoffice/staging /path/to/new-state
```

The fixture verifies the AArch64 main executable, license notice, a Writer
library and the GTK 3 plugin against the staged receipt. It assembles a small
ISO and checks those APK matches again after replacing a shared dependency.

## Nested QEMU system emulator

The AArch64 QEMU system stage records the selected `qemu-system-aarch64`,
`qemu-img`, X11 and dependency APKs in
`/usr/share/vinix/provenance/alpine-qemu-system.json`. The stage retains the
`packages` selection, signed Alpine 3.21 indexes, and APK archives for
receipt replay. The builder verifies both indexes against the pinned
AArch64 Alpine key, then checks every selected APK's index identity,
RSA signature, and payload SHA-256 before extraction. The locked publisher
updates the stage, package selection, and generated VNC helper source, and
restores earlier replacements if publishing the stage fails.
An authentication failure preserves the published outputs. To retry a
rejected cached input, replace the affected signed cache file explicitly.

The ISO manifest's optional `alpine_qemu_system` field binds the Alpine
receipt and identifies final regular files at the same paths with matching
bytes. The build copies UEFI firmware from the host and builds the Vinix
VNC client separately. The regular image inventory records the digests of
these separately supplied inputs.

The firmware receipt at `/usr/share/vinix/provenance/qemu-firmware.json`
records the size and SHA-256 of the firmware code, the variables template,
and any accompanying notice. Builds using both files automatically from
one QEMU directory keep its `edk2-licenses.txt` if present. If either
firmware path is supplied explicitly, set `VINIX_QEMU_FIRMWARE_LICENSE`
to provide the matching notice. The optional `*_SHA256` settings allow a
build to require specific code, template, or notice bytes before it
publishes the layer. An explicit license pin requires a notice.

When all three files match the published QEMU v11.1.3 distribution, the
receipt records its exact commit and the EDK II source tag documented by
that release. For other inputs it records the files and any supplied
notice. The optional `qemu_firmware` field binds this receipt to the final
regular files. Earlier images and manifests verify with the field absent.
[QEMU firmware sources and notices](https://github.com/qemu/qemu/blob/005c61c0ef6f6ae615283440b4bb7be51b2c6ddd/pc-bios/README)

Rebuild with `./scripts/build-qemu-system-aarch64.sh` and pass
`--with-qemu-system` to the AArch64 desktop builder to include both receipts.

```sh
v -cc clang -path '@vlib|@vmodules|.|build-support|tools/accounts' \
  -o /tmp/vinix-image-manifest build-support/isoboot/imagemanifest/main.v
v -cc clang -path '@vlib|@vmodules|.|build-support' \
  run tests/iso-qemu-system-provenance /tmp/vinix-image-manifest \
  build-aarch64-qemu-system/staging /path/to/new-state
```

The ISO fixture checks both AArch64 executables and the original X11 library
against their APKs. It replaces the shared library to exercise the final
match list and checks both firmware images and the bundled notice against
their receipt. Separate controls change a byte in each input to check that
manifest capture refuses mismatched firmware or notice bytes.

### Nested QEMU firmware provenance qualification

On 2026-12-03, three native tests passed and the production AArch64 QEMU
builder completed with retained signed Alpine 3.21 inputs at
`50065d9f70bd9850b037cbb00a1dc564c26bd304`. The default build preserved
both previously staged firmware images and added the joint EDK II notice.
The two images and the notice matched the official QEMU v11.1.3 release
files byte for byte. The explicit firmware override used the local
2048×1536 code image, recorded its digest and left both the upstream
identity and the notice absent. A wrong code digest pin failed and the
published code and receipt retained their checksums.

The stock and override unbooted ISO fixtures produced repeatable manifests
and verified alongside the original receipt-free ISO and manifest. All five
same-length mutations were rejected with a firmware or notice mismatch.
The evidence was restored and the complete typed inventory and all eight
ISO checks passed again. The archive is
`~/.local/state/vinix/section18-qemu-firmware.wYdtLB/qemu-firmware.tar.gz`
with SHA-256
`d5e1e432f27d10baa1f096979c6d4250952284cd275ef6889e62bbfcf96cbac5`.

## QEMU user-mode translators

The AArch64 x86 translation stage records the native `qemu-x86_64` and
`qemu-i386` APKs in `/usr/share/vinix/provenance/alpine-qemu-user.json`. The
receipt names each archive, version, SHA-256, declared license, and available
Alpine recipe metadata. The builder retains the `translator-packages`
selection next to its architecture-prefixed download cache for replay.

The builder verifies signed Alpine indexes with pins for AArch64, x86-64
and x86. It checks every selected APK for the requested runtimes before
extracting any package files. Cached signed indexes and APKs can rebuild
the stage offline. A failed verification or stage exchange preserves the
existing stage and cache. A successful translator-only build removes the
previous Wine-only package list and generated build files.

Run `./scripts/build-x86-translation-aarch64.sh --translator-only` to build
the translation layer. The AArch64 desktop builder includes the receipt
with `--with-x86-translation`. Its optional `alpine_qemu_user` manifest field
lists final files whose paths and bytes match the recorded APK payloads.
Vinix launchers and an executable supplied by a later overlay have their
own digests in the image inventory. Earlier images verify with the field
absent.

```sh
v -cc clang -path '@vlib|@vmodules|.|build-support' \
  -o /tmp/vinix-image-manifest build-support/isoboot/imagemanifest
v -cc clang -path '@vlib|@vmodules|.|build-support' \
  run tests/iso-qemu-user-provenance /tmp/vinix-image-manifest \
  build-aarch64-x86-translation/staging /path/to/new-state
```

## TinyCC in the V compiler layer

The AArch64 and amd64 V compiler stages record their four pinned Alpine v3.24
APKs in `/usr/share/vinix/provenance/alpine-tcc.json`. Each record includes
the selected version, archive SHA-256, declared license and available Alpine
recipe metadata. The builders retain the selection as `tcc-packages` beside
the downloaded APKs for receipt replay.

Each stage verifies the Alpine community index against the repository-pinned
key for its architecture. The four APKs must still match the original
archive SHA-256 pins. The builder checks their signatures, control identities
and payload digests before extracting any TinyCC file. The patched header
is applied to the verified payload.

The signed index archive is cached as `downloads/tcc-community-APKINDEX.tar.gz`
for offline builds. A cache with only the four APKs must fetch this index
once. An override of `VINIX_TCC_ALPINE_REPOSITORY` must serve `APKINDEX.tar.gz`
alongside the pinned packages. A failed verification leaves the prior
stage and cache in place.

The image manifest's optional `alpine_tcc` field binds the receipt and lists
regular files at their original paths whose bytes match the APKs. Vinix
patches the packaged `stddef.h` for musl compatibility, so the changed header
appears in the regular image inventory outside the APK match list. The V
compiler is built separately from its selected V source revision.

Rebuild the V layer with `./scripts/build-v-aarch64.sh` or
`./scripts/build-v-amd64.sh`, then include it in the desktop build. Earlier
images and manifests verify with the field absent. The fixture uses the
staged executable, libraries, and both an unchanged and a patched header.

```sh
v -cc clang -path '@vlib|@vmodules|.|build-support|tools/accounts' \
  -o /tmp/vinix-image-manifest build-support/isoboot/imagemanifest/main.v
v -cc clang -path '@vlib|@vmodules|build-support' \
  run tests/iso-tcc-provenance /tmp/vinix-image-manifest \
  aarch64 build-aarch64-v/staging /path/to/new-state
```

Use `x86_64` and `build-amd64-v/staging` for the amd64 layer.

## Hyprland runtime

The AArch64 Hyprland stage records the selected Alpine APKs for Hyprland,
foot, fonts, cursors, keyboard layouts, software rendering and their runtime
dependencies in `/usr/share/vinix/provenance/alpine-hyprland.json`. The stage
retains `runtime-packages.txt` and the downloaded APKs. The receipt records
each archive's SHA-256, declared license and available Alpine recipe metadata.

The builder authenticates both Alpine edge indexes and the full runtime and
build selections before extracting either closure. Each APK's control hash
must match its signed index entry, its signature must match the pinned
package key, and its compressed payload must match the control digest.
The pinned `capitaine-cursors-4-r1.apk` archive carries Alpine's previous
AArch64 signature. That key is accepted only for that archive.
[Alpine AArch64 key](https://github.com/alpinelinux/aports/blob/master/main/alpine-keys/alpine-devel%40lists.alpinelinux.org-58199dcc.rsa.pub)

Signed indexes and packages stay in `downloads` for offline builds. If the
legacy unpacked indexes are present, migration checks that their resolved
names, repositories, versions and control identities match the signed
selection. Unrelated index updates can pass this comparison. Invalid
inputs leave the existing stage and both selection files intact. The
publisher rolls back those files when publication fails. An interrupted
publication or incomplete rollback retains its private workspace for recovery.
Aquamarine still builds from the separately pinned source archive and the
authenticated Alpine sysroot. The compiler uses a fixed source prefix for
assertions and debug information across private build directories.

The image manifest's optional `alpine_hyprland` field binds the receipt and
lists regular files whose original paths and bytes match the selected APKs.
Vinix replaces the Aquamarine library with its rebuilt framebuffer backend
at the same path, so the replacement has an image digest outside the APK
match list. Materialized library aliases and the software renderer copied
to a private directory may also fall outside that match list.

Rebuild with `./scripts/build-hyprland-aarch64.sh`, then build the full
AArch64 desktop image with the staged Hyprland layer. Earlier images and
manifests verify with the field absent. The fixture checks the staged
Hyprland and foot executables and the rebuilt Aquamarine library.

```sh
v -cc clang -path '@vlib|@vmodules|.|build-support|tools/accounts' \
  -o /tmp/vinix-image-manifest build-support/isoboot/imagemanifest/main.v
v -cc clang -path '@vlib|@vmodules|build-support' \
  run tests/iso-hyprland-provenance /tmp/vinix-image-manifest \
  build-aarch64-hyprland/staging /path/to/new-state
```

## Docker runtime and offline smoke image

The AArch64 Docker builder records its runtime APK closure and the Alpine
`busybox-static` input to its offline smoke image in
`/usr/share/vinix/provenance/alpine-docker.json`. The receipt records each
archive's SHA-256, declared license and available Alpine recipe metadata.
The build directory retains both resolver selections, their combined
selection and the downloaded APKs.

Both Alpine indexes and all selected runtime and smoke-image APKs are
authenticated before either payload is extracted. The builder uses the
pinned Alpine AArch64 release key, verifies each APK control against the
signed index and checks the compressed payload digest. A complete signed
cache can rebuild offline. If the cache also has unpacked legacy indexes,
their contents must match the signed snapshots. Verification failures
leave the prior stage and offline image intact. The shared layer publisher
rolls back Docker selections and payloads on publication failure. It retains
the private workspace for recovery if rollback cannot finish.

An image that includes this Docker stage carries the optional `alpine_docker`
manifest field. It binds the receipt and lists regular files whose original
paths and bytes match the APKs. The Vinix launcher and generated offline tar
have separate image digests. The qualification fixture also verifies that
`bin/busybox` inside that tar matches the original APK's `bin/busybox.static`.
The dedicated Docker guest fixture consumes this stage. Earlier stages and
image manifests remain usable without the receipt.

```sh
./scripts/build-docker-aarch64.sh
v -cc clang -path '@vlib|@vmodules|.|build-support|tools/accounts' \
  -o /tmp/vinix-image-manifest build-support/isoboot/imagemanifest/main.v
v -cc clang -path '@vlib|@vmodules|build-support' \
  run tests/iso-docker-provenance /tmp/vinix-image-manifest \
  build-aarch64-docker/staging /path/to/new-state
```

## Minecraft support libraries

The AArch64 Minecraft builder records its Alpine support libraries in
`/usr/share/vinix/provenance/alpine-minecraft.json`. The build keeps the
selected package list and original APK archives. The receipt records each
APK's SHA-256, declared license, and available Alpine recipe metadata.

The build uses `alpine-resolve --signed-index` for `main` and `community`.
It pins the Alpine 3.21 AArch64 public key from the Alpine keyring and keeps
the original compressed indexes after verifying both signatures.
`alpine-provenance verify-packages` matches each package's compressed control
member to its identity in the signed index and verifies its own RSA
signature with the pinned key. The SHA-256 `datahash` from the authenticated
`.PKGINFO` verifies the compressed payload. The build requires OpenSSL or
LibreSSL. It keeps private copies of the APKs, verifies the entire selection
before replacing the stage or its retained inputs, and extracts the checked
payloads from that private workspace. [Alpine APK v2 format](https://github.com/alpinelinux/apk-tools/blob/master/doc/apk-v2.5.scd) ·
[APK v2 signature and payload verification](https://github.com/alpinelinux/apk-tools/blob/v2.14.9/src/package.c) ·
[APKINDEX identity encoding](https://github.com/alpinelinux/apk-tools/blob/v2.14.9/src/blob.c#L339-L348)

Use `ALPINE_MIRROR` to select a mirror.
To use a different signing key, set `VINIX_MINECRAFT_ALPINE_INDEX_KEY` to a
local PEM under its published filename and
`VINIX_MINECRAFT_ALPINE_INDEX_KEY_SHA256` to its independently pinned digest.
The same key must sign both indexes and every selected APK.
Use a trusted release input record to pin the exact index revision for a
reproducible build. [Official Alpine 3.21 keyring recipe](https://github.com/alpinelinux/aports/blob/3.21-stable/main/alpine-keys/APKBUILD)

The optional `alpine_minecraft` image manifest field lists regular files
whose paths and bytes match those APKs. It omits materialized aliases,
removed Gallium drivers, and paths overwritten by later layers. The Mojang
client and assets, patched LWJGL, and Vinix launchers have separate image
digests. The separate OpenJDK receipt still supplies `alpine_java`.
Earlier images and manifests remain verifiable.

Use `--alpine-only` to build the support libraries and receipt in
`alpine-staging` without adding the Java runtime or fetching game content.
The normal build continues to publish its complete layer under `staging`.

```sh
./scripts/build-minecraft-aarch64.sh --alpine-only
v -cc clang -path '@vlib|@vmodules|.|build-support|tools/accounts' \
  -o /tmp/vinix-image-manifest build-support/isoboot/imagemanifest/main.v
v -cc clang -path '@vlib|@vmodules|build-support' \
  run tests/iso-minecraft-provenance /tmp/vinix-image-manifest \
  build-aarch64-minecraft/alpine-staging build-aarch64-java/staging /path/to/new-state
```

Replay the production `--alpine-only` path with the retained signed indexes,
APKs, package list and receipt from the Minecraft support qualification.

```sh
v -cc cc -path '@vlib|@vmodules|build-support' run tests/minecraft/signed-alpine \
  scripts/build-minecraft-aarch64.sh /path/to/retained-stage /path/to/new-state
```

## Verification

Both userland build scripts completed with development tools enabled. The
AArch64 run disabled the optional runtime overlays. The builds used source
revision `b7a4e80873d09b6a1d030938a2350534a82dec16` with the provenance
changes in this commit applied. The archived and staged receipts were
byte-identical.

The image manifest tool recorded and verified ISO fixtures containing
7,324 AArch64 and 7,206 x86_64 initramfs entries from those builds. The
fixtures omitted the bundled Codex payload. Repeating each capture returned
the same bytes, including both receipt digests. Both manifests matched
`make` and `btop` from the APK payloads. A compact AArch64 fixture also
verified 898 entries, matched GCC and Zsh, and excluded the overwritten
`make` and omitted Vim and `btop` paths from its match lists.

The V receipt and image manifest tests passed. The verifier accepted two
manifests from earlier release builds and two earlier network-only fixture
manifests without regeneration. This qualification covered archive assembly
and ISO inventory verification.

The complete retained evidence is at
`~/.local/state/vinix/section18-alpine-userland.Pi9tSd`. The adjacent
`section18-alpine-userland.Pi9tSd.inventory.json` was recorded and verified
with `tests/packages/wine-workspace-archive.v`. Its SHA-256 is
`33a80a5939dbcc24605bd84e1004b1a7d2ab9bdd0d216d2c874aef3b4febaf60`.

### Base minirootfs verification

The recorder checked the existing 3.21.7 archive pin for each architecture
and recorded 15 installed packages and 88 regular paths in each receipt.
The ISO fixture for each architecture verified an unchanged BusyBox binary
and excluded the account file replaced by the fixture and the shell alias.
The earlier compact AArch64 fixture also verified with its original manifest.
Focused unit tests refused modified archive bytes, malformed metadata,
duplicate regular paths and architecture mismatches. The ISO checks used small
fixture images containing files from the real archives.

The fixture runs used source revision `715e1a4c2` with the minirootfs patch
applied. The source patch, pinned archives, fixture images and manifests,
and verification logs are in
`~/.local/state/vinix/section18-alpine-minirootfs.GD7rr9`. The verified adjacent
`.inventory.json` has SHA-256
`ca72e318d4df8f99243c7479d567567a6430892749ffb70a20764ee23ecd9bfd`.

### Nested desktop disk verification

The AArch64 nested desktop builder in `2db327216` recorded 15 packages from
the pinned Alpine 3.21.7 archive. Readback from its FAT image verified the
exact receipt and all 88 regular Alpine paths, including BusyBox and the
installed package database. The fixture also verified the init and desktop
executables, the Activity Monitor alias and the fixed resolution. A renamed
copy of the default archive produced the same receipt. A changed archive was
refused before image publication, and both build paths cleaned scratch
directories whose paths contained spaces.

The two native receipt tests and the ARM, x86 and sanitizer guest image tool
profiles passed. Two isolated AArch64 HVF boots produced byte-identical
1024×768 first-run frames. The boot of the readback-qualified disk left its
SHA-256 unchanged.

The verified archive matches the complete retained workspace, including the
pinned inputs, builder and readback logs, FAT images, and serial logs and
frames. It is `~/.local/state/vinix/section18-nested-desktop-alpine.27O0dr.tar.gz`
with SHA-256 `c8c8518ce46c00d7242c9b6db46ecdf2846461b56ba8d46404ac10e83645ad95`.

### X11 verification

Both production X11 builders completed in isolated staging directories with
revision `2ee9e6dc4`'s changes. Each architecture staged receipts for 123
Alpine 3.21 packages and four Alpine 3.20 packages. Replaying receipt capture
from the retained selections and APKs produced identical receipt bytes.

Both small ISO fixtures verified from revision `2ee9e6dc4`. Their manifests
matched `xauth` to Alpine 3.21, matched `libGL.so.1.2.0` to Alpine 3.20, and
excluded the replaced `xclock` and the newer `libGL.so.1.2.0`. Repeating
manifest capture gave identical bytes. Three V test files passed. Earlier
manifests for the 898-entry AArch64 and 7,206-entry x86-64 image fixtures
also verified unchanged.

The retained evidence is at `~/.local/state/vinix/section18-x11-provenance.Ov2AWn`.
It includes the selected archives, receipts, test ISOs, source patch and
build logs. Its verified adjacent `.inventory.json` has SHA-256
`bf26c9f7350422d4d32e617c692d9de830e49b0adb8dbfc24302450a8a268902`.

### Legacy GLX APK authentication qualification

Revision `4686ad834` authenticated the original four Alpine 3.20 legacy GLX
APKs per architecture. Cold and offline preparations reproduced the staging
tree on AArch64 and x86-64. Both selections and receipts matched the earlier
X11 qualification byte for byte. Eight native V test files passed.

The preparation fixture rejected an unsigned cache, the other architecture's
signed index, a modified signed index and a changed final APK before
extraction. The AArch64 X11 entrypoint failed on the wrong signing key and
preserved both prior stage receipts and the existing index cache.

Both unbooted ISO fixtures matched the newly verified `libGL.so.1.2.0` to
the legacy `mesa-gl` APK and verified the repeated manifests. This
qualification covered the production legacy GLX preparation step and
the unbooted fixtures. Full X11 build and runtime qualification remain open.

The signed inputs, source patch, logs, receipts and ISO fixtures are in
`~/.local/state/vinix/section18-legacy-glx-authentication.aG63xQ/legacy-glx-authentication.tar.gz`.
Complete byte and metadata comparison passed. Its SHA-256 is
`47b7feeda82df5e2b999b934b12c21e7e95a86d0a8143d5758296c16926757fd`.

### X11 community APK authentication qualification

Revision `a2eab3ffd` authenticated the 15 original Alpine 3.21 community APKs
on each architecture. The signed community indexes reproduced all 15
historical versions and control identities. The sampled signed main indexes
omitted 16 of the historical AArch64 selections and 18 of the x86-64
selections, including earlier musl and zlib releases. Authentication of the
complete main selection requires signed indexes with the historical rows.
[Alpine AArch64 community](https://dl-cdn.alpinelinux.org/alpine/v3.21/community/aarch64/)
· [Alpine x86-64 community](https://dl-cdn.alpinelinux.org/alpine/v3.21/community/x86_64/)

Both production X11 entrypoints staged Xorg, the two Xvfb variants, fbdev and
the Vinix bridge tools. Each reproduced the previous 123-package base receipt
and four-package legacy GLX receipt byte for byte. Staged `xauth` and `xclock`
matched the authenticated payloads. Both entrypoints rejected the other
architecture's community key with the prior receipts and download cache
intact and an empty sysroot. The cold and offline fixtures also refused unsigned
caches, modified signed indexes, changed historical selections and damage to
the final APK payload. Four native V test files passed.

Both unbooted ISO fixtures verified with identical repeat manifests. The
manifests matched `xauth` to Alpine 3.21 and `libGL.so.1.2.0` to the Alpine
3.20 legacy GLX APK. The deliberately replaced `xclock` was inventoried
separately. Full desktop ISO and runtime qualification remain open.

The signed indexes, community APKs, receipts, build logs and ISO fixtures are
in `~/.local/state/vinix/section18-x11-community-authentication.ROKxBh/x11-community-authentication.tar.gz`.
Complete archive byte and metadata comparison passed. The archive SHA-256 is
`9b3dc67ed8d1ab764b302a84c558e79c09aa19c485d71291713c5cd2a33ad42e`
and its inventory SHA-256 is
`66820bd22f5086e202f1d7c907dcec1d5d0fe880ab6446f720c015bda5d88715`.

### X.Org source archive qualification

Revision `c9f9c17df` passed cold and offline preparation of both upstream
source archives. The offline run checked the full receipt and read both
`COPYING` notices directly from the archives. Both production entrypoints
refused a modified fbdev archive before source or sysroot extraction and
preserved their prior receipts and download caches.

The complete AArch64 and x86-64 X11 layer builds reproduced all ten retained
stage checksums per architecture, including Xorg, both Xvfb variants and the
two Alpine APK receipts. Both unbooted ISO fixtures recorded and verified the
source receipt and both notices and reproduced their image manifests on
repeat capture. Full desktop image assembly and guest launch remain open for
this change.

The verified evidence bundle is
`~/.local/state/vinix/section18-xorg-sources.EHcFk3/xorg-source-provenance.tar.gz`.
Complete restore and comparison passed. The archive SHA-256 is
`4fd1f9f1bd42fc17a3c9aa62c66e08267f92aeda6e40cbb16f431d767d7ab17b`
and the inventory SHA-256 is
`9957ba8f632a136cb0263be4148c3539dbd87abf78d77b1c7432f03717b6330d`.

### Ruby runtime verification

The production Ruby staging script from `e583dc83f` recorded 17 cached
Alpine 3.21 APKs for AArch64. Replaying receipt capture from those selected
archives produced identical receipt bytes. The fixture matched both staged
executables, then verified an ISO containing the original Ruby binary and
a replaced Rake. The final match list included Ruby and omitted Rake.
Repeated manifest capture returned identical bytes.

Three V test files passed. The previous 898-entry AArch64 and 7,206-entry
x86-64 image fixture manifests also verified unchanged. This qualification
covered the Ruby staging script and a small ISO fixture. A production
desktop ISO rebuild remains open.

The complete stage, selected APKs, fixture ISO, source patch and logs are
under `~/.local/state/vinix/section18-ruby-provenance`. The retained
`ruby-overlay-proof.tar.gz` matched its original workspace and has SHA-256
`91fca1cd908e6d38b5e4d8ee04b0778f30eb05d85cc4a01583f5289be82050e8`.
Its verified adjacent inventory receipt has SHA-256
`17ce6bc51157c9a0f0f44313abf1480b025b6274758e6deeb939b19e6db52cb9`.

### Go toolchain verification

The production AArch64 builder at `22e08bf16` staged Go 1.23.9 and recorded
nine selected Alpine v3.21 APKs. Replaying the receipt from those archives
produced identical bytes. The three-entry ISO fixture matched the original
`go` binary to its APK, omitted the altered `gofmt` from its match list, and
produced identical manifest bytes on consecutive captures.

Three V test files passed. Earlier 898-entry AArch64 and 7,206-entry x86-64
fixture manifests also verified. The run qualifies Go staging and the small
ISO used for the manifest check.

The complete stage, APKs, fixture ISO, source patch and logs are in
`~/.local/state/vinix/section18-go-provenance/go-overlay-proof.tar.zst`.
The restored workspace matched all 5,997 paths, file bytes, types, modes,
link targets, and the `ld.gold` hard-link group. The archive has SHA-256
`2291e9fb609cf1d21d1c76c1b44c9e0349c23bfe3f0189949c8011aef5c33e87`.
The verified adjacent inventory receipt has SHA-256
`d8cc5a6a5f8957e41d8547339ebe57948cb629ef1a045990190f54d530782548`.

### OpenJDK verification

The AArch64 Java builder at `525491274` staged OpenJDK 25.0.5.1 and recorded
33 Alpine v3.24 APKs. Replaying the receipt from the retained archives yielded
identical bytes. The three-entry ISO fixture attributed the original `java`
launcher and excluded the replaced `javac` from the matches. Repeated captures
produced identical manifests. The two-entry fixture and earlier AArch64 and
amd64 ISO manifests verified with the OpenJDK receipt absent. Four native V
test files passed.

The stage, APK inputs, fixture ISOs, source revision and logs are in
`~/.local/state/vinix/section18-openjdk-provenance.bsPNGB`. The replayed OpenJDK
receipt has SHA-256
`281330415271ab46f0b3f1d377e993df43520034095130b4cd85e110d7df0d84`.
The checked sibling `.inventory.json` covers the complete retained workspace.
Its SHA-256 is
`98dd9bc3b9a594c8d02be8d352c59cdd209b95a6156bf4307c9ec72db4ef874f`.

### Firefox ESR verification

The production staging scripts with revision `fa4e55a77` recorded the
Alpine v3.22 Firefox ESR 140.11.0 closure from 124 AArch64 APKs and
125 x86-64 APKs. Replaying each receipt from its input archives produced
identical bytes, and both builders reused their completed staging caches.

The fixture ISO for each architecture matched the original Firefox
executable to its APK and excluded the replaced `application.ini` from
the match list. Both produced identical manifests on repeat capture.
Four native V test files passed, and the previously retained AArch64
and x86-64 musl fixtures verified with their original manifests.

The retained workspace `~/.local/state/vinix/section18-firefox-provenance.vJWy5L`
contains both production stages, source APKs and indexes, fixture ISOs,
source revision and test logs. The sibling inventory was recorded and
checked against the complete workspace. Its SHA-256 is
`e5cb251e8ef4eb0c31b0a033eaa26e6c222a48df703e6e6f3e093ea7605570ec`.

### Python runtime verification

The production staging scripts with revision `678207168` recorded 15 APKs
per architecture from Alpine v3.21, including CPython `3.12.14-r0` on
AArch64 and `3.12.16-r0` on x86-64. Independent replay from the input
archives produced byte-identical receipts. The stage builds and ISO
checks ran on the workstation, with the interpreter inspected as data.

Both unbooted fixture ISOs matched `/usr/bin/python3.12` to its APK and
excluded the deliberately replaced library. Each manifest was identical
on repeat capture and passed verification. All four native receipt and
image manifest test files passed. The earlier Firefox fixture manifests
verified on both architectures.

The stage outputs, source archives, SDK pins, source revision, fixture
ISOs and test logs are in
`~/.local/state/vinix/section18-cpython-provenance.3qHjta`. The sibling
inventory was recorded and checked against the retained workspace. Its
SHA-256 is
`7382c3e364963b0166272c1a2fdaa59d133178e6cc36495d78610e940f5b9f6e`.

### Chromium runtime verification

The production AArch64 stage with revision `f68240807` resolved and
recorded 182 APKs from Alpine v3.21. The captured digest for Chromium
`136.0.7103.113-r0` matched the archive, which declares `BSD-3-Clause`.
Replaying the receipt from the downloaded APKs produced identical bytes.
The builder reused the completed stage on a repeat invocation.
[Alpine Chromium package](https://pkgs.alpinelinux.org/package/v3.21/community/aarch64/chromium)

The unbooted ISO fixture reproduced the desktop's ELF interpreter rewrite.
The manifest recorded the rewritten executable's digest and attributed the
unchanged resource pack to the Chromium APK. Repeat captures were identical
and passed verification. All six native V test files passed, and the older
AArch64 and x86-64 Python fixture manifests still verified.

The production stage, input APKs and indexes, fixture ISOs and logs are in
`~/.local/state/vinix/section18-chromium-provenance.9rDYTS`. The checked
sibling `.inventory.json` covers the complete retained workspace. Its
SHA-256 is
`de5a3e4df04889bd8cdab74535bef835019514a8e4220840539675e6490f91ec`.

### LibreOffice runtime verification

The AArch64 production stage at `ed354e595` recorded 281 source APKs from
Alpine v3.22. The manifest's Writer `25.2.5.2-r0` hash matched the downloaded
APK and its declared license was `MPL-2.0`. Replaying the receipt from the
downloaded archives produced identical bytes, and a repeat production run
reused the cached stage.
[Alpine LibreOffice Writer package](https://pkgs.alpinelinux.org/package/v3.22/community/aarch64/libreoffice-writer)

The unbooted ISO fixture matched the program binary, license notice, Writer
library and GTK 3 plugin to their APKs. It excluded the deliberately replaced
Python interpreter from the match list. Repeat manifests were identical.
All four native receipt and image manifest test files passed, and older
AArch64 and x86-64 Python fixture manifests still verified.

The production stage, source APKs and indexes, ISO fixtures and logs are
retained in `~/.local/state/vinix/section18-libreoffice-provenance.kEhhdH`.
The verified sibling `.inventory.json` has SHA-256
`2deaca08e322446f2586fea21b76aeacd4fadc15ac89165ee0455c78a80d659b`.

### LibreOffice APK authentication qualification

Revision `09142b746` authenticated the two historical Alpine 3.22 AArch64
indexes and the original 281 LibreOffice APKs before extraction. The
production migration and warm replay reproduced the ordered package list,
receipt, staged paths, modes, symlink targets, bytes and all 613 hard-link
groups. The Chromium fixture's `--compare-tree` mode compared the retained
and newly produced LibreOffice stages and kept its original log banner.

On case-sensitive HFS+, the signed-cache fixture migrated the older cache
and replayed the branch-specific cache with the mirror unavailable. An
unsigned cache, a changed unpacked index, a damaged signed index, a
substituted last APK and a changed final payload all failed before extraction
and preserved the prior stage and cache. An immutable stage forced the
final publication step to fail. The previous package list was restored and
the protected stage remained in place. An APFS smoke exercised the existing
atomic exchange for Ruby. The publisher also linked statically against musl
for AArch64 and x86-64.

All six native V test files passed. The unbooted AArch64 ISO fixture at the
feature revision verified repeat manifests over six initramfs entries. It
attributed the application binary, license notice, Writer library and GTK 3
plugin to their APKs and excluded the replaced interpreter.

The compact evidence archive includes both signed indexes, the signed
selection, receipt, logs, tools and ISO fixture. The original APK files
remain in the historical evidence above. The archive and a fresh restoration
passed complete byte and metadata verification at
`~/.local/state/vinix/section18-libreoffice-authentication.caYRIG/libreoffice-authentication.tar.gz`.
Its SHA-256 is `d3c6e8cb73f31b565d0da32c7458c27f51e055059f034a0933217e170b75a33f`.
The inventory SHA-256 is `7714c3f76b720f228cb49ac0a767b669a8e8e4012504dbf61198cae9087f49af`.

### Nested QEMU system verification

The production AArch64 stage at `2fd671bcd` recorded 56 Alpine v3.21 APKs.
The emulator and image tool were both `9.1.2-r1`, and the emulator's APK
declared `GPL-2.0-only AND LGPL-2.1-only`. Replaying the receipt from the
selected archives and rerunning the staging script produced identical bytes.

The unbooted ISO matched both executables to their APKs, omitted the replaced
X11 library from the matches, and inventoried the host firmware at its
staged digest. Consecutive captures returned identical manifests. All four
native test files passed, and earlier AArch64 and x86-64 manifests verified.

The production stage, source APKs, firmware input pins, fixture ISOs and
logs are retained in `~/.local/state/vinix/section18-qemu-prov.ymdQKW`.
The verified sibling `.inventory.json` has SHA-256
`8a78d18c4b77fde69d860541eb577d348a6ef36cb70def9f52c3aaacdd780ed3`.

### QEMU user translator verification

The production `--translator-only` builder at `5e2a6e5d8` recorded two Alpine
v3.21 `9.1.2-r1` APKs. Both declared `GPL-2.0-only AND LGPL-2.1-only` and
named the Alpine recipe commit. Rebuilding with the verified APK and index
cache reproduced the receipt, both translators, the launchers, and the
translated smoke fixture byte for byte.

Two unbooted ISO fixtures passed the production manifest verifier. The first
matched both AArch64 translator executables to their APKs. The second
retained the i386 match and independently inventoried the substituted x86-64
executable. Both captured the launcher digests and produced identical
manifests on repeat capture. All four native receipt and manifest test files
passed, and earlier AArch64 and x86-64 manifests verified.

The archive matched the complete retained workspace, including package
inputs, both builds and the ISO fixtures. It is
`~/.local/state/vinix/section18-qemu-user-provenance.FcGprb.tar.gz` with
SHA-256 `3f3666b6d6d6ef69a1ea9f03a3a123f52ebd81dde9bd5130de950dabcc245c42`.

### Developer tools verification

The AArch64 production builder at `f0c6793bb` staged 77 Alpine v3.21 APKs.
A second build verified the original index and APK digests before reusing
the cache. That build reproduced the package selection, the receipt,
seven checked ELF executables and the smoke script.
GNU `grep` at its relocated path matched the exact bytes from the APK.

The production ISO assembler wrapped the full developer overlay in an
unbooted AArch64 image. Its two manifest captures were identical, and the
release verifier checked all 8,043 initramfs entries. Bash, CMake, GDB, Git
and Radare2 matched their original APK paths. The moved GNU `grep` and the
locally built smoke controller appeared in the image inventory outside the
package matches. The Ninja command alias remained a symlink.

All four native receipt and image manifest test files passed. Earlier
AArch64 and x86-64 manifests also verified.

The retained production inputs, both stages and ISO fixtures are in
`~/.local/state/vinix/section18-developer-tools-provenance.GyZJHz.tar.gz`
with SHA-256 `a51bc5d93a7caf2d0df8668a7ff16729943d13e843571f89e9c63f27398bd845`.
The archive contains hard links from Alpine. The live workspace passed the
typed inventory check, and a full restore matched the source workspace.

### Developer tools APK authentication qualification

Revision `0e3042966` authenticated the original Alpine v3.21 `main` and
`community` snapshots and all 77 historical AArch64 developer-tools APKs.
The cached production build reproduced the exact selection and provenance
receipt. The existing Chromium fixture's tree comparison mode checked the
two developer-tools stages for matching paths, modes, bytes, symlinks, and
all three hard-link groups. The comparison omitted only the native smoke
compiler audit JSON, which contains randomized host work paths. The smoke
executable itself matched byte for byte.

Seven native test files passed. The signed-layer fixture downloaded from a
local signed mirror and reproduced the stage from the warmed cache after
the mirror was removed. It refused five cases before extraction, covering
unsigned and changed legacy caches, a corrupted signed index, a substituted
APK, and a damaged payload. Forced publication refusal left the protected
prior stage in place, restored its package list, and cleaned private scratch.

An unbooted AArch64 ISO from the feature revision matched all 77 package
records. Repeated manifest collection matched byte for byte, and the
production verifier checked all 8,043 initramfs entries.

The proof retains the ISO, manifest, signed indexes, receipt and logs in
`~/.local/state/vinix/section18-developer-tools-authentication.2iI0Xc/developer-tools-authentication.tar.gz`.
The archive SHA-256 is
`0c328b48bb13539e63d9269e8271c382fe65910300924fa0544afd724e525c63`.
The inventory SHA-256 is
`1e9c084eee9ce3c5aff2eb382e8fe006823e66aacf429e078769bb26a08346b8`.
A fresh restoration matched the byte and metadata inventory and passed ISO
verification again. The separate historical developer-tools archive retains
the original APKs and the SDK.

### TinyCC verification

Both production V layers built with the provenance implementation at
`de21d9729`, using V source `edda834b9`. The builders verified four pinned
Alpine v3.24 community APKs per architecture. The packages were
`0.9.27_git20250619-r1` and declared `LGPL-2.1-or-later`. Receipt replay from
the retained archives reproduced the staged bytes for both architectures.
The x86-64 build used a private copy of the retained Alpine sysroot with
`libdl.a` and `libatomic.a` restored from its cached packages.

Each unbooted ISO attributed the staged executable, header and libraries to
their four original APKs. Both inventories recorded the staged digest of
the patched `stddef.h` outside the APK matches. Repeat captures were
identical. The fixture rejected an architecture mismatch, all four native
test files passed, and earlier manifests verified on both architectures.

The production stages, pinned APKs, replayed receipts, ISO fixtures and
logs are retained in `~/.local/state/vinix/section18-tcc-provenance.IGMnx3`.
The verified sibling `.inventory.json` has SHA-256
`6c84e89f627dc4fbb69f669ed4350dc54b9fea9e120f7b257c402294a6aa8ab3`.

### Hyprland verification

The production AArch64 builder at `a81786b60` staged 147 Alpine edge APKs
and rebuilt its patched Aquamarine backend. The Hyprland `0.54.3-r0` APK
declared `BSD-3-Clause` and recorded its Alpine recipe commit. Replaying
the receipt directly from the downloaded APKs and rerunning the builder
with those cached archives produced identical receipt bytes.
[Alpine Hyprland package](https://pkgs.alpinelinux.org/package/edge/community/aarch64/hyprland)

The unbooted ISO fixture matched `Hyprland` and `foot` to their APKs. The
same inventory recorded the rebuilt Aquamarine binary at its staged digest
without attributing it to the Alpine APK. Repeat captures returned identical
manifests. All four native receipt and image manifest test files passed,
and the verifier accepted earlier AArch64 and x86-64 ISO manifests.

The stage, source archives, compiler logs and ISO evidence are retained in
`~/.local/state/vinix/section18-hyprland-provenance.obV5vt`. The verified
sibling `.inventory.json` has SHA-256
`b2114f13f580805aa601c60efec53034cf5b1fb44974b2e60ea6f41941cccbe9`.

### Hyprland APK authentication qualification

Revision `811c4ad27` verified both signed Alpine edge indexes and all 198
distinct original APKs before extracting either closure. The signed
snapshots retain the selected control identities from the original unpacked
indexes. The production replay reproduced both ordered package lists and
the runtime receipt byte for byte, covering 147 runtime and 87 build
packages with 36 in both lists. Alpine's previous AArch64 key verified
`capitaine-cursors-4-r1.apk`. The current pinned key verified the other
197 APKs and both indexes.

All six native test files passed. The production builder completed a cold
run using the original APKs from a local mirror and reproduced the stage
with that mirror offline. The fixture refused a cache without a signed
index, a changed legacy control identity, a damaged signed index, a
substituted runtime APK and a corrupted build-only payload before any
extraction. Forced publication failure restored the previous stage and
both selection files and left the newly downloaded APK unpublished.

The original package control scripts are omitted from the stage. The
rebuilt Aquamarine library retained SONAME `libaquamarine.so.11` and used
the stable `/usr/src/vinix/hyprland` source prefix. The unbooted AArch64
ISO from the detached revision verified the Alpine Hyprland and foot
bytes, the full runtime receipt and the separate Aquamarine digest.
Terminfo names in the comparison reflect the case-sensitive test volume
and the original case-insensitive build volume.

The compact archive contains the signed indexes, public keys, selection
and receipt evidence, qualification logs, and unbooted ISO. The archive
passed a fresh restoration and the restored ISO verified. It is
`~/.local/state/vinix/section18-hyprland-authentication.NbsWRi/hyprland-authentication.tar.gz`
with SHA-256 `12e8058d235e6767d72679a1b3f9de1ac2e26789662092cb0c24bacae94dd96a`.
The complete original APKs and Aquamarine source remain in the historical
workspace above.

### Docker runtime verification

The AArch64 production builder at `3735133d5` staged 14 Alpine v3.21
runtime APKs and the `busybox-static` APK for its offline smoke image.
Docker Engine `27.3.1-r5` declared `Apache-2.0`, and BusyBox
`1.37.0-r15` declared `GPL-2.0-only`. Both recorded their Alpine recipe
commits. A second build from the pinned indexes and APKs reproduced the
receipt, staged executables and offline tar byte for byte.

The unbooted ISO fixture matched the exact engine, CLI, containerd, runc
shim and runc binaries to their APKs. It verified the nested BusyBox bytes
and the separate image digests for the generated tar and Vinix launcher.
Repeat captures returned identical manifests. All four native receipt and
image manifest test files passed. Earlier manifests from both architectures
also verified.

The archive matches the complete retained workspace, including both builds,
source archives, and ISO evidence. It is
`~/.local/state/vinix/section18-docker-provenance.y2kr3S.tar.gz` with
SHA-256 `9a8aa7e85e832348388597b66f261e27508d48109198c0a685547697f4ce4489`.

### Docker APK authentication qualification

Revision `1b19d37e1` authenticated both historical Alpine v3.21 signed
indexes and all 15 selected AArch64 APKs before extraction. The cached
production replay reproduced the 14-package Docker runtime, the
`busybox-static` selection, the provenance receipt, and the offline
BusyBox tar. The staged and offline-image trees matched the previous
build in paths, modes, link targets, and bytes.

All seven native test files passed. A local signed mirror supported the
cold build, and the cached inputs reproduced both payloads with the
mirror offline. The fixture refused unsigned and changed legacy caches,
a damaged signed index, a substituted runtime APK, and a corrupted smoke
payload before extraction. Forced publication failure preserved the
previous stage, restored its associated selections and offline artifacts,
and left the uncached BusyBox APK unpublished.

The unbooted AArch64 ISO built from `1b19d37e1` recorded all 15 APKs and
verified 8 initramfs entries. Repeat inventory captures matched. The
fixture also checked the nested BusyBox executable against its source
APK. The Docker daemon was not started for this qualification.

The archive and fresh restoration both verified, including the restored
ISO. The archive is
`~/.local/state/vinix/section18-docker-authentication.Yo1D5B/docker-authentication.tar.gz`.
Its SHA-256 is
`c0b9bf61ac42d9f53371af8f53a549cad143b0abefcd814db49fe33b2153b212`.
The inventory SHA-256 is
`011babebabd3a033cce56d4969deef4fdfb8a1b9896a8e4456fa7eb5199f3de8`.
The historical Docker provenance archive retains the original APKs.

### Authenticated Docker runtime qualification

Two AArch64 QEMU runs used the retained production stage from `1b19d37e1`
with networking disabled. The boot ISOs matched the authenticated stage's
engine, CLI, containerd, shim, runc, launcher, receipt and offline BusyBox
tar byte for byte. In both guests, Docker 27.3.1 answered the packaged
CLI's version query and imported and inspected the offline BusyBox image.

The kernel from `14021c7db` returned `ETXTBSY` when runc 1.2.2 executed its
sealed clone through `/proc/self/fd/6`. The kernel from `592f679ab` with the
exact change in `746eac36b` reached container mount setup. That change lets
native exec coexist with an older writable description only for a memfd
with definitive write, shrink and grow seals and no live write-capable
shared mapping. The older kernel reproduced `ETXTBSY` in the new probe.
[runc sealed executable clone](https://github.com/opencontainers/runc/blob/v1.2.2/libcontainer/dmz/cloned_binary_linux.go)

On both Vinix architectures, `memfdcreate` and `memfdseals` passed. The
checks refused unsealed images, images sealed only against future writes
and resizing, and images with an implicitly sealed write-capable mapping.
They admitted execution once the image was permanently immutable. The
sealing probe ran 64 races between sealing and writable mapping admission
on each architecture. Separate private ext2 runs passed ordinary writer
and executable exclusion through hard links and independent mount views,
including truncation refusal and release after the last executable owner
exited. Both ext2 images passed `e2fsck -fn`.

The first BusyBox command still stops at runc's `/proc` mount setup. Its
proc-root-relative `openat2` on `thread-self/fd/` uses
`O_PATH|O_NOFOLLOW|O_CLOEXEC` with `RESOLVE_BENEATH|RESOLVE_NO_XDEV|RESOLVE_NO_MAGICLINKS`.
Vinix returns `EOPNOTSUPP` because its supported `RESOLVE_BENEATH` subset
also requires `RESOLVE_NO_SYMLINKS`. This lookup must permit the confined
`thread-self` symlink while rejecting magic-link traversal and mount
crossings. The existing container, TTY, PID namespace and cgroup smoke
assertions remain unqualified for this signed stage.
[runc procfs lookup](https://github.com/opencontainers/runc/blob/v1.2.2/vendor/github.com/cyphar/filepath-securejoin/procfs_linux.go#L213-L253)

Both boot ISOs, the focused probes, checksums, serial logs and source pins
are retained at
`~/.local/state/vinix/section18-docker-runtime.V4A6pV/docker-runtime-qualification.tar.gz`.
The archive and fresh restoration verified. Archive SHA-256 is
`cb23c0f4649be89fc73e171dbcadd8d2a49d5a9a516519e6c4f5fcb1063862da`.

### Minecraft support library verification

Revision `4ed57bbe7` staged 55 AArch64 Alpine v3.21 APKs through the
production builder's `--alpine-only` path. Replaying the same package
selection and archives reproduced the receipt byte for byte. The build
left the normal game stage and game cache absent.

An unbooted AArch64 ISO fixture matched the gcompat library and Mesa software
renderer to their APKs. The materialized glibc alias and a FreeType path
replaced by a later layer were omitted from the matching files. The
retained OpenJDK launcher still matched its separate Java receipt.
Repeat captures returned identical manifests. All four native receipt and
image-manifest test files passed. Earlier AArch64 OpenJDK and x86-64 Python
and Alpine userland inventories verified unchanged. The larger x86-64 replay
needed a retry after the host's temporary extraction directory ran out of
space.

The complete support-stage workspace and source APKs and the compact replay
proof were checked against their durable archives in
`~/.local/state/vinix/section18-minecraft-provenance.Vc3aom`.

| Archive | SHA-256 |
| --- | --- |
| `minecraft-complete.tar.gz` | `ad996600a834ba42c2439ccc05b32043e9d3064fc1881d36f651ad6abc3ed54d` |
| `minecraft-qualification.tar.gz` | `b277e424c044bdb7080ee91b84000a7017776f77dd836ad9d5b660a377c9bde0` |

### Signed repository index verification

Revision `650440da6` verified the original v3.21 AArch64 main and community
indexes retained from the Minecraft support build. Their signatures use
Alpine's `RSA` scheme with SHA-1. The key from the packaged keyring matched
the Alpine 3.21 aports PEM byte for byte, with SHA-256
`d11f6b21c61b4274e182eb888883a8ba8acdbf820dcc7a6d82a7d9fc2fd2836d`.
[Official Alpine 3.21 AArch64 key](https://github.com/alpinelinux/aports/blob/3.21-stable/main/alpine-keys/alpine-devel%40lists.alpinelinux.org-616ae350.rsa.pub)

Ten cases each passed on OpenSSL 4.1.0 and LibreSSL 3.3.6. The positive
receipts matched the original compressed files and both independently
unpacked indexes. The verifier refused a change to the signed gzip header
even though the unpacked index was identical. It also refused an unsigned
index, a missing payload, an extra gzip member, a wrong pin, and an
unrelated key both under its original name and under the signer's name. The
temporary workspace with spaces was empty after both runs. All four
native provenance, resolver and archive test files passed. Replaying the
existing Minecraft stage reproduced its package receipt byte for byte.

```sh
v -cc cc -o "$alpine_tool" build-support/alpine-provenance.v
v -cc cc -path '@vlib|@vmodules|build-support' run tests/alpine-index-signature \
  "$alpine_tool" "$saved_inputs" "$alpine_key_path" "$other_key_path" "$fresh_work"
```

The typed archive comparison passed over the full retained proof, including
both original indexes, public keys, receipt and refusal outputs, test logs
and input hashes. It is stored at
`~/.local/state/vinix/section18-alpine-signed-index.JmGXeq/alpine-index-qualification.tar.gz`
with SHA-256
`1757900b0df1a73ee6ec06084e9c29ec08b4eeca8b6de13345f5a8fc6348e3d4`.

### Signed repository resolution qualification

Revision `693c6c7d4` resolved the retained Alpine 3.21 AArch64 `main` and
`community` indexes directly. The signed and raw inputs reproduced all 55
entries from the saved Minecraft package manifest byte for byte. The
maintained wrapper reproduced the same manifest in both modes.

All 18 signature and resolver cases passed on both OpenSSL 4.1.0 and
LibreSSL 3.3.6. They checked that a wrong key pin or a changed gzip header
in the second index leaves standard output empty and that both option
orders reject mixed signed and raw inputs. Missing arguments and unresolved
dependencies also left standard output empty. Four native test files passed,
including the existing raw CLI and resolver policy tests.

```sh
v -cc cc -o "$alpine_tool" build-support/alpine-provenance.v
v -cc cc -o "$alpine_resolver" build-support/alpine-resolve.v
v -cc cc -path '@vlib|@vmodules|build-support' run tests/alpine-index-signature \
  "$alpine_tool" "$saved_inputs" "$alpine_key_path" "$other_key_path" "$fresh_work" \
  "$alpine_resolver" "$saved_minecraft_packages"
```

The archive and its complete file inventory were verified against the
original inputs, logs, manifests, and refusal outputs. The archive is
`~/.local/state/vinix/section18-alpine-verified-resolver.qNw2Mq/alpine-verified-resolver.tar.gz`
with SHA-256
`515f71574369b0bdc3666d2bd8f68faf255b88aff3a627b24265ea14715ef1df`.

### Signed Minecraft build qualification

Revision `d81cfdc45` verified the retained Alpine 3.21 AArch64 `main` and
`community` indexes before staging all 55 support APKs. The package list
matched the original byte for byte. The package provenance matched after
excluding the original mirror URL because the replay used local files.
The bundled PEM matched the key in the previously qualified Alpine keyring
and the public aports source. The two indexes downloaded from the official
mirror on December 3, 2026 verified with that key.
[Official Alpine 3.21 keyring recipe](https://github.com/alpinelinux/aports/blob/3.21-stable/main/alpine-keys/APKBUILD)

A missing override pin, wrong pin, and tampering with the second repository
each stopped the build before it replaced the verified selection, stage, or
retained signed indexes. The fixture had the earlier unpacked indexes in its
cache. All four native resolver, receipt, and archive test files passed.
The unbooted ISO fixture verified the image manifest, matched gcompat and
the Mesa software renderer, and verified the separate OpenJDK attribution.

The full replay, source patch, failure results, and official index receipts
matched the complete retained inventory in
`~/.local/state/vinix/section18-minecraft-signed-index.GzMdZx/minecraft-signed-index.tar.gz`.
Its SHA-256 is
`859bdf935e0f35e8e3063474e911cebe9a274742c7184d725ceb8b7217c63e3d`.

### Minecraft APK authentication qualification

Revision `1d1c0c122` authenticated all 55 retained Alpine 3.21 AArch64
Minecraft APKs by matching their signed-index identities, verifying each
package's RSA signature and checking its payload SHA-256. The support files
and package selection matched the previous build byte for byte. The receipt
matched after accounting for the replay's local mirror URL.

Substituting another genuine signed APK for the last package or altering the
last package's payload preserved the complete stage, selection, receipt and
retained indexes. The mirror held a genuine copy of the last APK during both
refusals. A native test changed only the RSA signature member of a genuine
APK and verified refusal with both the selected control and payload intact.
All five native test files and all 18 existing index and resolver cases
passed. The index fixture ran on both OpenSSL 4.1.0 and LibreSSL 3.3.6. The
unbooted ISO fixture verified the image manifest, the gcompat and Mesa
software renderer provenance, and the separate OpenJDK attribution.

The complete 729-entry inventory, replay, source patch, and test and ISO
evidence were verified in
`~/.local/state/vinix/section18-minecraft-apk-integrity.zP34CH/minecraft-apk-integrity.tar.gz`.
Its SHA-256 is
`64f2ddc0c5eda1122a3559c95819c879b493d2e05de372abaccab37a17d90b5a`.

### Network tools APK authentication qualification

Revision `abea7cde7` authenticated the `main` and `community` indexes and all
39 selected Alpine 3.21 APKs per architecture. The AArch64 and x86-64 builds
ran on macOS with retained release inputs. Both builds matched the previous
package list and staged paths, modes, link targets and file bytes.

Both builders rejected a modified cached community index, a substituted final
APK and a final APK with a changed payload before extraction. The full prior
stage and publication files survived all refusals. A real stage exchange
failure on an immutable destination preserved the prior stage and restored the
package list and GTK helper. Both concurrent warm builds finished with the
mirror unavailable and published the expected output.

The unbooted ISO inventory matched 371 files to the 39 APKs for each
architecture, including the PAM OpenSSH server, curl, Git and ping. The same
inventory verified on repeat capture. Six native test files passed, and the
Minecraft replay checked the shared public-key location against all 55 of its
retained APKs. The publisher linked as a static Linux/musl ELF for both
architectures. Publication behavior was exercised on macOS.

The complete 3,133-entry network replay inventory and archive were verified
against the retained workspace. The archive is
`~/.local/state/vinix/section18-network-apk-integrity.U9dBTe/network-apk-integrity.tar.gz`
with SHA-256
`bf7cde1798e00543eba409e3827c852a62a80be0c84ebb30eb77be4dabc38800`.

### Go APK authentication qualification

Revision `46f572512` verified both Alpine 3.21 repository indexes and all
nine retained AArch64 Go APKs. A replay with the default mirror URL matched
the original retained package list, receipt, staged paths, modes, link targets
and file bytes. The cold local-mirror build matched the corresponding legacy
build and the warm replay succeeded with the mirror unavailable.

A damaged cached community index, a substituted final APK and an altered
final APK payload were rejected before extraction. An immutable stage on
macOS forced a late publication failure and the previous stage and package
list survived. Both network-tools entry points also passed their existing
corruption, publication failure and competing offline publication checks
with the shared publisher.

All six native test files passed. The AArch64 unbooted ISO fixture retained
the nine-package receipt, attributed the Go executable and excluded a
deliberately replaced `gofmt`. The publisher linked as a static Linux/musl
ELF for both architectures. Publication was exercised on macOS.

The archive at
`~/.local/state/vinix/section18-go-apk-integrity.1HkelZ/go-apk-integrity.tar.gz`
has SHA-256 `1cbabcc485def6c7d4d596fe3c1fe2cd3fb3a938a8afbe8426f2612b2b9d22fb`.
The streaming checker refused archive hard links. A full restore matched
26,995 paths and all four hard-link groups to the retained proof. The
sibling `original-inventory.json` has SHA-256
`77103b7b8c1b5f8645df4c7d4ad154c8cb07b45c4b672081a897f58e0b6fc4fa`.

### Ruby APK authentication qualification

Revision `aeb559e49` verified the Alpine 3.21 `main` and `community` indexes
and all 17 curated AArch64 Ruby APKs. The previous Ruby evidence retained
an unpacked index, so this test pinned a fresh signed Alpine 3.21 snapshot.
The curated names and order matched the historical selection, with seven
maintained package versions newer in the signed snapshot. [Alpine 3.21 AArch64 packages](https://dl-cdn.alpinelinux.org/alpine/v3.21/main/aarch64/)

The cold signed build matched the legacy builder's package list, provenance
receipt and staged runtime from the same APKs. Extracting only authenticated
payloads omitted the two maintenance scripts `.post-deinstall` and
`.post-upgrade` that the legacy extraction had copied into the stage root.
The offline replay reproduced the signed stage. A corrupt cached index, a
substituted final APK and an altered final payload each preserved the prior
stage and receipt. A forced macOS stage exchange failure preserved the
stage and restored the previous package list.

Both AArch64 Vinix guests passed the full Ruby smoke, with Ruby 3.3.10 from
the historical stage and Ruby 3.3.14 from the signed snapshot. The unbooted
ISO fixture verified the 17-package receipt, attributed Ruby and excluded
the deliberately replaced Rake. All six native test files and the Go shared
fixture replay passed. The publisher linked as a static Linux/musl ELF on
both architectures, and publication ran on macOS.

The verified 12,224-entry archive is
`~/.local/state/vinix/section18-ruby-apk-integrity.59eNPo/ruby-apk-integrity.tar.gz`.
Its SHA-256 is
`efba0714dc0d7034f2766c96cc471d0622a4a0f13fb9bd72402990b2bc405f5a`.

### OpenJDK APK authentication qualification

Revision `04a19b318` authenticated the two retained Alpine 3.24 indexes and
all 33 AArch64 APKs for OpenJDK 25.0.5.1. The signed replay matched the retained
package list, staged paths, modes, link targets and bytes, including the
provenance receipt and the generated 118-certificate Java trust store. The
cold fixture matched a same-input pre-change build, and the warm fixture
rebuilt with the mirror unavailable.

The fixture rejected an altered signed index, a substituted final APK, and
an altered final APK payload before extraction. It preserved the previous
stage and package list when macOS refused replacement of an immutable stage.
Seven native test files passed, and the publisher statically linked for
Linux AArch64 and x86-64. The unbooted ISO fixture attributed `java` to its
APK, excluded a replaced `javac`, and verified its legacy control image.

The AArch64 Vinix QEMU guest listed the staged CA store, compiled and ran
the Java class, and packaged and ran it from a JAR. The class verified file,
SHA-256, thread and loopback behavior. With default W^X, HotSpot refused to
initialize its executable heap. The smoke passed in 9.0 seconds with Vinix's
explicit root compatibility request in the disposable guest.

The full evidence bundle is in
`~/.local/state/vinix/section18-openjdk-apk-integrity.ylu3FG/openjdk-apk-integrity.tar.gz`.
Its complete named-root comparison passed. The archive SHA-256 is
`3be5f03dc5bb504375732c24849ff243ce0fcce3ee4a34a3113a68f883290b15`.

### Nested QEMU system APK authentication qualification

Revision `0d1ae65c0` authenticated the retained Alpine 3.21 `main` and
`community` indexes and all 56 selected AArch64 APKs. The signed rebuild
with the default mirror URL matched the previous stage's paths, modes, links
and bytes, including its provenance receipt, package list and generated VNC
source. These outputs produced the content key
`4c577cc9d0440beaab7cb964057bdbde82414c43d02d863974c96d04890cfb86`.

A cold local-mirror build reproduced the same-input legacy stage. A damaged
cached index, a substituted final APK and an altered final payload each
failed before any APK extraction. An immutable stage on macOS forced the
final exchange to fail. The prior stage remained accessible and both the
package list and generated VNC source reverted to their previous contents.
A warm build authenticated the cached inputs and reproduced the stage with
the mirror offline.

The AArch64 unbooted ISO fixture attributed both `qemu-system-aarch64` and
`qemu-img` to their APKs and excluded a deliberately replaced X11 library
from the package matches. Both host-supplied UEFI images and the locally
compiled VNC helper appeared in the image inventory as separate files. The
six native Alpine and image-manifest test files passed, as did 34 RFB
protocol, pixel, Xlib and ownership traces with ASan and UBSan. The publisher
linked as a static Linux/musl ELF for AArch64 and x86-64. The publication
controls ran on macOS.

The disposable AArch64 Vinix guest ran both staged QEMU 9.1.2 binaries and
created and checked a 2 MiB QCOW2 image. The older full nested runner stopped
with the same outer Vinix panic, `Could not start init process`, on both the
authenticated and legacy stages before it reached the packaged QEMU launch.

The retained kernel predates compressed initramfs support. The repaired
runner boots a plain USTAR module and completed the full nested boot on both
stages. [Nested boot qualification](qemu-nested.md#nested-boot-qualification)

The complete 3,075-entry archive verified against the retained workspace at
`~/.local/state/vinix/section18-qemu-system-apk-integrity.i1adup/qemu-system-apk-integrity.tar.gz`.
Its SHA-256 is
`2131c4077952eec8afdfce84072857218953421a4f12b4e0607b2a5ac3a05450`.

### Firefox ESR APK authentication qualification

Revision `cea078a6e` authenticated four signed Alpine 3.22 indexes and the
original 124 AArch64 and 125 x86-64 APKs for Firefox ESR 140.11.0-r0. The
older workspace held unpacked indexes. The newly downloaded official
`main` indexes unpacked to the historical bytes. The official `community`
snapshot had changed, and its selected APK lists and retained APK bytes
matched on both architectures. The stage and provenance receipt reproduced
the historical files, permissions and link groups. Extraction from the
verified payload omitted six APK signatures and maintenance files that the
previous extraction had left at the stage root. [Alpine 3.22 AArch64 packages](https://dl-cdn.alpinelinux.org/alpine/v3.22/community/aarch64/) · [Alpine 3.22 x86-64 packages](https://dl-cdn.alpinelinux.org/alpine/v3.22/community/x86_64/)

Cold builds with a configured branch and warm builds with the mirror offline
passed on both architectures. The builders refused an unsigned legacy cache,
a changed signed index, a substituted final APK and a modified final payload
before extraction. Forcing the final stage exchange to fail restored the
previous package list and removed newly retained downloads. Seven native
test files passed, and the publisher statically linked for Linux AArch64 and
x86-64. The publication controls ran on macOS.

Both unbooted ISO fixtures attributed the Firefox executable to its APK,
excluded the deliberately replaced `application.ini` and produced identical
manifests on repeat capture. The normal AArch64 Vinix QEMU browser runner drew
the offline smoke page through the private X11 bridge and reported PASS.
The x86-64 checks covered staging, cache failures and ISO attribution.

The stage, signed APK inputs, fixture ISOs and logs are in
`~/.local/state/vinix/section18-firefox-apk-integrity.JmjFsK/firefox-apk-evidence.tar.gz`.
A full restore matched all paths, modes, bytes and 439 hard-link groups.
The archive SHA-256 is
`1aa99215dbf0b513e580463e9649e328a7fbf1c858d933db244059807e0e4793`.
The separate `guest-aarch64/guest.tar.gz` restored to the exact booted archive
and has SHA-256
`48a95d2f1459f6ae1827eb0da36393f890b79291d071f31659eec455e52bf4fd`.

### Chromium APK authentication qualification

Revision `17ec5848d` migrated the retained signed Alpine 3.21 indexes and
authenticated the original 182 AArch64 APKs, including Chromium and
SwiftShader `136.0.7103.113-r0`. The package list, provenance receipt and
complete staged tree matched the historical build, including all 287
hard-link groups.

Cold and offline builds passed with a configured branch. The builder refused
an unsigned cache, an altered signed index, a substituted final APK and a
damaged final payload before extraction. A forced final stage exchange
failure on macOS preserved the prior stage, package list and download cache.
Nine native test files passed, and the publisher statically linked for
Linux AArch64 and x86-64.

The unbooted AArch64 ISO fixture attributed the unchanged resource pack to
its package and recorded the patched browser executable's final digest.
Repeat captures matched and the image manifest passed verification.

The production stage, signed inputs, ISO fixture and verification logs are in
`~/.local/state/vinix/section18-chromium-apk-authentication.6SPm09/chromium-apk-authentication.tar.gz`.
The archive restored with identical paths, modes, bytes and hard-link groups.
Its SHA-256 is
`b08e76fe4696b8f1c9fe31fad4f4ffbb753a0513a552bb138c0995f1621f4a06`.

### Python APK authentication qualification

Revision `0dba1c373` authenticated both signed Alpine 3.21 indexes and all
15 selected APKs per architecture. Both current snapshots selected CPython
`3.12.16-r0`. The x86-64 receipt also matched the earlier stage's receipt
byte for byte. [Alpine AArch64 package snapshot](https://dl-cdn.alpinelinux.org/alpine/v3.21/main/aarch64/) · [Alpine x86-64 package snapshot](https://dl-cdn.alpinelinux.org/alpine/v3.21/main/x86_64/)

Cold and offline production runs on both architectures reproduced the
receipt, staged runtime and package selection from the same inputs. Both
rejected an unsigned cache, a modified signed index, a substituted final
APK and a changed final payload before extracting any package. Forcing
stage replacement to fail preserved the prior stage, selection and cache.
Six native test files passed, and the publisher linked statically for
Linux AArch64 and x86-64.

Both unbooted ISO fixtures attributed the versioned interpreter to its
APK and excluded the deliberately replaced shared library. Repeat manifest
capture produced identical output and verified. The staged interpreter was
inspected as data, and these checks did not execute it.

The source patch, signed inputs, stage outputs, ISO fixtures and logs in
`~/.local/state/vinix/section18-python-apk-integrity.1qTKJp/python-apk-authentication.tar.gz`
passed complete byte and metadata comparison. The archive has SHA-256
`ee1dd1af30b46ffe37cc5ae6e890560e8593426149528dc204d98576c496a6c7`.

### QEMU user-mode APK authentication qualification

Revision `67816a79c` verified all 33 AArch64 and two x86-64 APKs in the
retained translator-only build against its original signed Alpine 3.21
indexes. The output reproduced the historical stage, selections and
provenance receipt. The default Wine build reused the signed indexes and
authenticated 238 APKs, comprising 33 AArch64, 104 x86-64 and 101 x86
inputs. Its Wine patches and launcher build passed.
[Alpine 3.21 keyring recipe](https://github.com/alpinelinux/aports/blob/3.21-stable/main/alpine-keys/APKBUILD)

Cold, tampering and concurrent offline build controls passed. An unsigned
legacy cache, a modified signed index, a substituted x86-64 APK and an
altered APK payload were refused before extraction. A forced final exchange
failure restored the previous stage, Wine-only companions and package
cache. Six native test files passed. A separate real-APK replay rejected a
modified RSA signature. The publisher built as static Linux executables
for AArch64 and x86-64.

Both unbooted ISO fixtures verified. The unmodified translators matched
their Alpine APKs, and the modified executable was inventoried separately.
A disposable AArch64 Vinix guest ran the static x86-64 translation smoke
program and executed dynamic x86-64 and i386 BusyBox through the shipped
launchers. The guest reported all three successes and powered off. This
runtime check covered the Linux translation paths.

The source patch, translator-only stage, ISO fixtures and full guest
workspace matched
`~/.local/state/vinix/section18-qemu-user-apk-integrity.0fUOHs/qemu-user-apk-qualification.tar.gz`
by content and metadata. Its SHA-256 is
`a8cf4b6cefbb245019251b72a8aa8aa795602f8210f1d9bfba555c166d7c7b43`.
The default Wine stage and its selected APK caches remain in
`~/.local/state/vinix/section18-qemu-user-apk-integrity.0fUOHs/wine-current`.
The verified sibling `wine-current.inventory.json` has SHA-256
`72b24f901f5d8ed01c8120dd156eef9fa88a6916a37faf5e7d65578f42135e2d`.

### TinyCC APK authentication qualification

Revision `f31b1583b` built both production V layers using V source
`edda834b9`. Each verified the Alpine v3.24 community index and all four
originally pinned TinyCC APKs. The selected packages were
`0.9.27_git20250619-r1`. The selection, provenance receipt and patched
`stddef.h` matched the prior qualified build byte for byte.

Both cold fixtures filled their caches from a retained signed mirror, then
produced identical receipts, selections and payloads with the mirror
unavailable. Each rejected the other architecture's signing key, a modified
signed index and a modified APK. Both production scripts also rejected a
changed cached APK before translating V or changing an existing stage.
Six native test files passed.

Both unbooted ISO fixtures matched the TinyCC executable, libraries and
unmodified header to their APKs and inventoried the patched header
separately. The qualification covered production staging and ISO
verification.

The signed inputs, complete production and fixture workspaces, source patch
and logs are in
`~/.local/state/vinix/section18-tcc-apk-authentication.sw8wgy/tinycc-apk-authentication.tar.gz`.
The archive passed complete byte and metadata comparison. Its SHA-256 is
`28eb8f864e487b70d37471f36bc3bfcca10a9ed751660ed9b2a72dbbd1e62a17`.
