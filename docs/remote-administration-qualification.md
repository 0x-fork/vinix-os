# Remote work, administration and observability

This records the implementation and qualification for [roadmap section 18](../roadmap.md#18-remote-work-administration-and-system-observability).

| Area | Available workflow | Remaining qualification or implementation |
| --- | --- | --- |
| Remote desktop | An ordinary desktop account can approve one RFB viewer over SSH and separately allow app and window control. Physical input returns the connection to view-only. In view-only mode the local user can consent to a one-shot clipboard or file transfer or arm one short audio clip. Extended Clipboard supports UTF-8 and legacy viewers use Latin-1. An incoming file of up to 8 MiB stays in memory until the local user chooses a new destination. Lock, blanking and exit revoke the share. The private session journal records approved starts, stops and input control changes. A third-party client outside the guest passed the consent and lock workflow. [Screen sharing](remote-screen-sharing.md) | Further device classes and qualification across separate physical machines. |
| Organization administration | Pin an OpenSSH user CA, bind an exact principal to an account, and check a certificate's signature and validity. An operator can review a principal through TLS-verified LDAP and issue or renew certificates on a workstation using the pinned CA key in their SSH agent. Discover up to 16 enrollments for one pinned authority per host under its account lock. A workstation can collect inventories from up to eight explicitly pinned SSH hosts, review them against LDAP, compare approved receipts offline and select one unchanged enrollment for separately authorized revocation after confirmed absence. Read current network interfaces and their link properties and addresses, including links without an IPv4 address. Read connected routes and default gateways grouped by output interface. Review and apply local host mappings and DNS profiles, review a static IPv4 address and gateway for a boot entry, or review and change the live address, prefix and gateway together on static `eth0`. A live trial restores the prior profile at its deadline unless confirmed or superseded. `vinix-fleet` reviews signed package additions across explicitly pinned SSH hosts and applies or audits one reviewed host at a time. An operator can retain a private audit of the full approved package closure and inspect its coverage offline. Two-target fixtures exercised deployment over real SSH. [Organization SSH](remote-organization.md), [fleet directory comparison](fleet-directory-comparison.md), [network interface inventory](network-interface-inventory.md), [managed hosts](managed-hosts.md), [managed DNS](managed-dns.md), [static IPv4](managed-ipv4.md), [fleet deployment](fleet-deployment.md) | Directory-wide synchronization, unattended certificate issuance and renewal, multi-interface configuration, and fleet rollout across physical hosts. |
| Process observability | Activity Monitor shows cgroup membership and a bounded per-process history of CPU, GPU, memory, network payload, event wakeups and scheduler dispatches after an idle scan. Its Groups view displays live direct and subtree counts when it can verify the kernel count file in the reader’s namespaces. It also displays verified hierarchical CPU time, charged memory, cumulative disk bytes, memory pressure, and CPU and disk throttle event counts. It shows subtree task counts and peaks, the selected group's configured limit, and denials charged to that group. CPU time and disk bytes include work from exited descendants. The selected group also shows the configured memory high threshold and hard limit, with their cumulative events. The view labels sampled process counts, CPU time or resident memory when the relevant live values are unavailable. GPU time totals the sampled current members. The Energy view shows average CPU package power on supported x86-64 RAPL systems. The owner can opt in to private aggregate Resources chart history that continues in their desktop session while the app is closed. Privilege-filtered kernel records capture final counters by process identity after exit. [Activity Monitor qualification](../tests/activity-monitor/README.md), [resource groups](resource-groups.md) | Additional kernel group counters, per-process energy, physical wakeup attribution, and physical GPU validation. |
| System diagnostics | Private, bounded JSON Lines journals cover graphical boot, managed OpenSSH lifecycle, supervised user services, native GUI app crashes and response deadlines, abnormal hosted X11 exits, and X11 bridge and supported client responsiveness. The owner can also read bounded, escaped stdout and stderr tails for registered desktop services through the same-UID session broker. Authentication text logs rotate between two private files. Desktop boot starts continuous collection of kernel security decisions. A boot UUID correlates journal records and security snapshots, and `show` and count-only `export` can filter by uptime within the current boot or a named retained boot. `follow` streams new journal records for up to 30 seconds under the caller's existing journal permissions. `vinix-diagnostics inspect` samples scheduling state, thread count and a syscall number for an authorized process or thread. `observe` samples the same task once per second for up to 30 seconds and can include its user stack. `stack` samples up to 16 user instruction addresses outside the journal. `failures` reports retained signal deaths and nonzero exits, including unsupervised processes. `crashes` reports bounded user instruction addresses for eligible fatal CPU exceptions and seccomp process kills, including programs outside desktop supervision. A workstation tool can resolve function names and source lines for single stacks and complete observations from stable captured maps and pinned ELF bytes. [System diagnostics](system-diagnostics.md), [authentication audit](administration.md), [offline symbolization](user-stack-symbolization.md) | Automatic hang detection for hosted clients without EWMH ping and unsupervised apps, core reports and automatic stacks for additional failure classes, and broader system log coverage. |
| Administration | `vinix-admin help` exposes authenticated lifecycle controls for user-managed services and the packaged OpenSSH listener, plus accounts, storage, networking, package updates, application policy and diagnostics. Administrators can validate and request an OpenSSH reload, see whether security event collection is running, and flush a snapshot to the private log. Reviewed storage actions create, grow or remove live mappings. Growth and removal bind the kernel boot identity, mapping generation and current geometry. The process diagnostics commands use the caller's inspection permissions. The desktop owner can query event-loop health through the session broker. A workstation command reviews and stages an approved signed system ISO. The operator can atomically select signed media for separate trial boots, check a live boot receipt against the signed image inventory, and restore an earlier selection. On a prepared UEFI ext2 disk, the operator can install the signed candidate into an alternate slot and verify a disk-only receipt against the signed inventory and EFI partition UUID. Root can also collect current-boot first-frame evidence alongside the installed receipt. The desktop owner can collect a fresh health receipt and the workstation can verify responsiveness on that same signed installed boot. The workstation can also collect and verify three fresh samples from one explicitly pinned SSH host. A reviewed offline x86-64 OVMF update stages one candidate boot and preserves the default boot order. A reviewed promotion puts the candidate first in a fresh VARS copy and retains the former default as fallback. A workstation can require three successful pinned SSH samples from the candidate's verified boot before writing that copy. A private per-VM selector can choose a verified digest and prepare a fresh writable copy for next launch, with earlier templates retained for recovery. One command can select the reviewed promotion after pinned SSH health checks and preserve an intervening selector change. A managed x86-64 guest can start with the selected template. A timed one-shot trial accepts signed readiness and pinned SSH health or cold-boots the original after the candidate exits. The signed installation fixture can reset its guest if the candidate fails to produce a verified receipt by a deadline. [Administration commands](administration.md), [system update review](system-update-review.md), [alternate installation](iso-partition-install.md) | Lifecycle control for other system daemons, automated signed deployment into installed slots, unattended readiness collection and rollback beyond managed QEMU, shared data migration, one-shot selection on other firmware, and physical installation qualification. |
| Releases | Stable and preview channels, deterministic inventories of final ISO contents, and byte matches to recorded Alpine minirootfs and APK inputs in the base, network tools, toolchain, utilities, X11, legacy GLX and AArch64 Ruby, Go and OpenJDK layers. New media carry the Limine source pin and license notices with firmware file hashes checked by the image manifest. The Firefox ESR and Python runtime inventories bind APK hashes and declared licenses to matching installed files on both architectures. The AArch64 Chromium and LibreOffice inventories record source APKs and identify files that match the packaged bytes. The native musl receipt links the rebuilt loader, alias and copyright notice to its pinned source and build inputs. The production kernel has a fixed-epoch build mode for AArch64 and x86-64. The compact AArch64 devtools layer and the AMD64 Alpine base userland build reproducibly from pinned inputs. The compositor and four native desktop services build reproducibly on both architectures from pinned source, sysroots and compiler runtime. An optional receipt ties those binaries and the diagnostics boot link in the final image inventory to the qualified overlay. The ISO builders produce identical bytes from fixed inputs with `SOURCE_DATE_EPOCH`. Two independent assemblies on each architecture replayed verified production desktop release components. The release driver can sign the asset checksums with an operator-supplied key. [Release management](release-management.md), [reproducible assembly](reproducible-iso-assembly.md), [native desktop builds](reproducible-native-desktop.md), [AArch64 devtools](reproducible-devtools-layer.md), [AMD64 Alpine userland](reproducible-amd64-alpine-layer.md), [Alpine provenance](alpine-userland-provenance.md) | Provenance for remaining package layers, independent reproducible production builds of complete images and package layers, and enrollment of a trusted project release signing key. |

## Remote desktop and diagnostics verification

The kernel retains the rejected user instruction address for a dumpable
process killed by seccomp. The AArch64 and x86-64 guest checks matched the
reported address to the syscall instruction, verified the exit identity,
and confirmed that private stack records leave the aggregate export unchanged.
[Syscall policy crash qualification](system-diagnostics.md#read-retained-user-crash-stacks)

The packaged OpenSSH and RFB transport fixture passed on AArch64 and x86-64.
It checked cross-account socket denial, silence before local consent,
framebuffer delivery, a remote key event and EOF after stopping the share.
On AArch64, the graphical QEMU replay also checked local consent in the
desktop UI, a composed frame over SSH, and Super+L returning to the greeter
and disconnecting the viewer, using the desktop build from `f2cfd1d2e`.
Separate compositor and guest fixtures exercised one-shot clipboard consent,
sensitive local paste and transfer revocation. [OpenSSH fixture](../tests/remote-screen-sharing/ssh/README.md) · [Clipboard verification](remote-screen-sharing.md#verification)

Extended Clipboard transferred UTF-8 in both directions on AArch64 and
x86-64 guests. Unmodified LibVNCClient 0.9.15 passed a native round trip.
The socket checks covered one-shot consent, bounds, and revocation.
[Unicode clipboard qualification](remote-screen-sharing.md#verification)

The local sharing panel can cancel a pending outgoing clipboard transfer.
The compositor and both guest architectures verified that canceling a
queued send preserves video and an independently approved incoming transfer.
The socket fixture also verified viewer disconnect when a packet was
already partly transmitted.
[Clipboard send cancellation qualification](remote-screen-sharing.md#clipboard-send-cancellation-qualification)

The private sharing journal records completed clipboard writes to the
viewer and local copies of received text. The compositor checked exactly
one event per outcome and kept clipboard contents out of the journal.
Both guest architectures checked one-shot delivery over RFB sockets.
[Clipboard outcome journal qualification](remote-screen-sharing.md#clipboard-outcome-journal-qualification)

The local user can cancel a pending incoming clipboard grant or discard
received text. An explicit action records a fixed event in the private
session journal. Both guest architectures ignored late clipboard text after
cancellation and verified that video and a separately approved clipboard send
could continue.
[Clipboard receive cancellation qualification](remote-screen-sharing.md#clipboard-receive-cancellation-qualification)

Graphical guests on both architectures verified incoming Extended Clipboard
through packaged OpenSSH. The ordinary desktop account approved and copied
one message, pasted its exact text into local search, and canceled a second
receive. The same viewer continued to receive video until local lock.
[Graphical OpenSSH clipboard qualification](remote-screen-sharing.md#graphical-openssh-clipboard-qualification)

The graphical OpenSSH guests also exercised outgoing clipboard consent.
A local Calculator copy reached the external viewer after approval. A
replay and a canceled send delivered no text, and the viewer continued to
receive video until local lock. The private journal recorded the send and
cancellation.
[Graphical OpenSSH outgoing clipboard qualification](remote-screen-sharing.md#graphical-openssh-outgoing-clipboard-qualification)

The graphical OpenSSH guests also checked remote input after an explicit
local control grant. A local key took control back and reached Calculator.
Later viewer input left the application unchanged while video continued
until local lock. Both private journals recorded the grant and its return.
[Graphical OpenSSH control takeback qualification](remote-screen-sharing.md#graphical-openssh-control-takeback-qualification)

The private session journal records when an approved RFB viewer completes
the handshake. The compositor records completion after writing the full
server initialization message. The approval event records the user's
decision before the handshake starts. Both guest transports distinguished
completion from an expired partial handshake and refused a foreign UID.
[RFB handshake qualification](remote-screen-sharing.md#rfb-handshake-qualification)

The sharing panel clears pending local approval when the viewer disconnects.
Both guest transports checked that disconnect wakes the consent wait, a stale
approval leaves the connection silent, and a fresh invitation still works.
[Pending viewer disconnect qualification](remote-screen-sharing.md#pending-viewer-disconnect-qualification)

An approved share stops when the valid framebuffer size changes. Its private
journal records the cause without recording the dimensions or viewer data.
Both guest architectures verified that a new share at the new size requires
fresh consent. The headless compositor verified one fixed-field event.
[Framebuffer resize stop qualification](remote-screen-sharing.md#framebuffer-resize-stop-qualification)

After local approval, the private session journal distinguishes an RFB
handshake deadline from outgoing writes that stall. Both guest transports
verified the timeout reasons, and the headless compositor checked the
fixed event fields and silence before consent.
[Approved connection timeout qualification](remote-screen-sharing.md#approved-connection-timeout-qualification)

The private screen-sharing journal records protocol rejection for an
approved RFB connection. Both guest transports reported the rejection,
and the headless compositor verified one fixed-field event with no viewer
bytes. The same preapproval input left the journal unchanged.
[Approved protocol rejection qualification](remote-screen-sharing.md#approved-protocol-rejection-qualification)

The private session journal distinguishes desktop teardown from an exclusive
display handoff. The headless compositor verified that a client which
refuses to close leaves the share active and that an accepted close or
handoff disconnects the viewer without recording an application path.
[Approved desktop teardown qualification](remote-screen-sharing.md#approved-desktop-teardown-qualification)

An approved remote-control grant expires after five minutes. The viewer's
held input is released and the connection returns to view-only. Starting
another grant requires a fresh invitation and local approval. Both guest
architectures verified continued video after expiry. The headless compositor
checked held-input cleanup and the private journal record.
[Remote control expiry qualification](remote-screen-sharing.md#remote-control-expiry-qualification)

The local user can approve a 15-minute view-only share. The fixed deadline
closes the viewer and transfer sockets, and the private journal records a
timed viewing expiry. Both packaged transport guests passed the deadline
and socket closure checks. The headless compositor also refused a save
dialog submitted at the deadline before the next frame.
[Timed viewing qualification](remote-screen-sharing.md#timed-viewing-qualification)

The local status panel shows the time remaining on a timed view. The
taskbar badge shows the time remaining on an active control grant, which
would end if the local user opened the panel. Both guest transports
checked the countdown against the actual deadlines.
[Sharing deadline display qualification](remote-screen-sharing.md#sharing-deadline-display-qualification)

The sharing panel counts down the open invitation and the time to approve
a connected viewer. The timer switches to the consent deadline when the
viewer connects. Both guest transports checked the last millisecond of
each stage and the socket closure at consent expiry.
[Invitation countdown qualification](remote-screen-sharing.md#invitation-countdown-qualification)

The local sharing panel can pause and resume video during a view-only share.
While paused, the viewer keeps the last completed frame and any timed share
keeps its original deadline. Separate transfer approvals remain active.
Pausing during a partial frame closes the viewer connection.
[Video pause qualification](remote-screen-sharing.md#video-pause-qualification)

The private screen-sharing journal records successful local video pauses and
resumes. The count-only export includes both outcomes. Pausing during a
partial frame records the existing local stop outcome.
[Video pause journal qualification](remote-screen-sharing.md#video-pause-journal-qualification)

The AArch64 and x86-64 graphical QEMU replays exercised the local pause
and resume controls through the packaged OpenSSH path for an ordinary
desktop account. The viewer received no frame bytes while the desktop
changed, then received the new picture on the same connection. A local
lock ended a second pause and closed the viewer while SSH stayed connected.
Both guests checked the resulting private journal sequence.
[Graphical video pause qualification](../tests/remote-screen-sharing/ssh/README.md#graphical-video-pause-qualification)

The local sharing panel can set a one-time 15-minute deadline on an active
untimed view-only share. Both guest transports verified expiry and transfer
revocation. The AArch64 graphical replay clicked the local control while
its viewer used packaged OpenSSH, and verified continued frames on the
same connection. The private journal recorded the deadline decision.
[Active viewing limit qualification](remote-screen-sharing.md#active-viewing-limit-qualification)

The local user can also shorten an active view-only share to five minutes.
The headless compositor checked the local action, paused video and the
private journal. Both QEMU transport guests kept the viewer connected until
the shortened deadline and revoked pending transfers at expiry.
[Five-minute viewing limit qualification](remote-screen-sharing.md#five-minute-viewing-limit-qualification)

The AArch64 and x86-64 graphical OpenSSH fixtures ran the full five-minute
countdown. Each viewer received a pixel-matched frame near the deadline,
then reached EOF before local lock. The original SSH forward stayed up
and refused a new viewer. The owner-only journal independently recorded
expiry at about 300 seconds on both guests.
[Graphical viewing expiry qualification](remote-screen-sharing.md#graphical-openssh-viewing-expiry-qualification)

The local panel can cancel pending clipboard, file and audio transfers in
one action. Both guest transports closed the transfer sockets and kept the
same timed viewer receiving frames. Canceling a partly written clipboard
message disconnects the viewer. The headless compositor verified one private
journal record for the bulk action.
[Bulk transfer cancellation qualification](remote-screen-sharing.md#bulk-transfer-cancellation-qualification)

The stock LibVNCClient `ppmtest` client on the macOS QEMU host connected to
the AArch64 guest through packaged OpenSSH, waited for local consent,
matched the captured frame against the compositor, and saw EOF at Super+L
while SSH stayed connected. Host and guest used the same physical machine.
[Third-party viewer verification](../tests/remote-screen-sharing/ssh/README.md#third-party-client-outside-the-guest)

The headless compositor recorded local share approval, control revocation
on physical keyboard input, and the stop events from switching user and
viewer disconnect. The private journal uses a fixed component, with zero
PID and numeric detail. Export includes aggregate counts.
[Sharing activity](remote-screen-sharing.md#review-sharing-activity)

After the local user takes back keyboard or pointer control, the sharing panel
confirms that the viewer can still watch. The compositor test opened the
panel through the local badge, observed another frame on the same viewer
socket, and verified one revocation event and no panel action to restore
remote control.
[Local control return qualification](remote-screen-sharing.md#local-control-return-qualification)

An approved share now records a fixed cause when the local user stops it,
the viewer disconnects, the session switches, the display blanks, or the
desktop prepares to sleep. The headless compositor checked event order and
the private journal fields, including a connection closed before approval.
[Screen sharing stop attribution qualification](remote-screen-sharing.md#screen-sharing-stop-attribution-qualification)

The private session journal distinguishes deadline expiry for locally
approved clipboard and file transfers in both directions.
Expiry records contain only the fixed event fields. The compositor and
guest transport fixtures checked the four deadlines and cleanup.
[Transfer expiry qualification](remote-screen-sharing.md#transfer-expiry-qualification)

The private sharing journal also records when an approved viewer-audio upload
expires before playback. The headless compositor checked one fixed-field event
per expired grant and payload-free aggregate counts. Both guest architectures
verified the upload deadline and closure of the expired audio socket.
[Viewer audio upload expiry qualification](remote-screen-sharing.md#viewer-audio-upload-expiry-qualification)

The same journal now records local approvals to send or receive clipboard
text or files, and to receive an audio clip. Native compositor tests checked
the approval counts, fixed fields and owner-only journal mode.
[Transfer approval journal qualification](remote-screen-sharing.md#transfer-approval-journal-qualification)

The private journal records explicit cancellations from the sharing panel
for queued clipboard sends, outgoing and incoming files, and viewer audio.
Headless compositor tests verified one fixed-field record per local
cancellation and count-only export. Automatic cleanup preserved the
counts. The transport regression passed on both guest architectures.
[Transfer cancellation journal qualification](remote-screen-sharing.md#transfer-cancellation-journal-qualification)

The compositor records a private journal event when it finishes writing a
file response to the viewer socket or saves an incoming file at the local
destination. The headless cases checked one event per successful transfer
and verified that filenames and payloads stayed out of the journal. Both
architectures passed the packaged OpenSSH transfer regression.
[File transfer outcome qualification](remote-screen-sharing.md#file-transfer-outcome-qualification)

The private sharing journal also records when the playback worker has
successfully drained an approved viewer audio clip. The native tests
verified the fixed metadata and cancellation and worker failure handling.
Both graphical OpenSSH guests recorded one completion for the clip they
played and omitted the second clip interrupted by local lock.
[Viewer audio playback journal qualification](remote-screen-sharing.md#viewer-audio-playback-journal-qualification)

The private sharing journal records an unsuccessful exit of an approved
audio playback worker. The headless compositor checked one failure record,
the viewer's continued connection, and silence for a locally cancelled clip.
The record omits audio payload and worker details.
[Viewer audio playback failure qualification](remote-screen-sharing.md#viewer-audio-playback-failure-qualification)

Graphical QEMU guests on AArch64 and x86-64 also exercised the failure
through packaged OpenSSH with a busy OSS playback device. An approved clip
received no success response and left one owner-only failure event. The
same RFB connection delivered a new frame before local lock closed it.
[Graphical playback failure qualification](remote-screen-sharing.md#graphical-openssh-playback-failure)

The outbound file offer also passed through packaged OpenSSH on AArch64
and x86-64. The ordinary account that owned the share downloaded the exact
binary once with curl. OpenSSH reported filesystem permission denial for the
other authenticated UID. Separate headless compositor tests exercised the
local file picker and approval controls. [File-offer verification](../tests/remote-screen-sharing/ssh/README.md)

The packaged OpenSSH and curl fixture also uploaded and saved a binary file
on AArch64 and x86-64. It checked the saved bytes, denial for a different UID,
and refusal to overwrite. Separate headless compositor tests exercised local
upload approval and saving through the picker. [Incoming file verification](remote-screen-sharing.md#verification)

Screen sharing withholds frames while either file-transfer picker is open
and resumes on the first complete picker-free render when video is otherwise
active. Both guest transports and the headless compositor verified the
frame boundary. The compositor also checked that retained thumbnails and
glass backdrops cannot carry picker pixels into the resumed share.
[File transfer picker privacy qualification](remote-screen-sharing.md#file-transfer-picker-privacy-qualification)

Application-requested system file and folder choosers use the same privacy
boundary. The native compositor verified through a local RFB peer that
replacing a chooser and partial repaints keep pixels private until a full
clean frame is composed. Manual video pause remains in force. Both guest
architectures passed the transport suite.
[Application file picker privacy qualification](remote-screen-sharing.md#application-file-picker-privacy-qualification)

Graphical AArch64 and x86-64 runs used an outside OpenSSH client. The active
desktop approved the upload, refused an occupied filename, saved the exact
payload to a new owner-only file, and revoked a separate pending upload on
lock. The other authenticated UID was denied, and locking closed RFB while
SSH remained connected. [Graphical incoming file qualification](../tests/remote-screen-sharing/ssh/README.md#graphical-incoming-file-qualification)

Graphical guests on both architectures also staged one outgoing file through
the local picker and fetched its exact bytes through pinned OpenSSH. They
refused requests before consent, from another UID, on replay and after
cancellation. The same viewer received updated video until local lock. The
private journal recorded one completed transfer and one cancellation.
[Graphical outgoing file qualification](remote-screen-sharing.md#graphical-openssh-outgoing-file-qualification)

Both graphical guests also held one RFB frame request open while the outgoing
file picker was visible. Changing the local selection sent zero bytes to the
viewer. After confirmation, the same request returned a clean frame that
matched the local display pixel for pixel.
[Graphical picker privacy qualification](remote-screen-sharing.md#graphical-openssh-picker-privacy-qualification)

Graphical guests also locked the desktop with a file selected in the outgoing
picker and still awaiting local confirmation. Lock closed the pending viewer
request without sending pixels or opening a transfer socket. The pinned
OpenSSH tunnels stayed connected.
[Graphical open-picker lock qualification](remote-screen-sharing.md#graphical-openssh-lock-with-an-open-picker-qualification)

Both graphical guests refused a second SSH viewer authenticated as the
desktop owner while the approved viewer was active. After the first viewer
disconnected, the local desktop required a new invitation and separate local
approval before the replacement viewer could receive a frame.
[Graphical viewer reinvitation qualification](remote-screen-sharing.md#graphical-openssh-reinvitation-qualification)

Both graphical guests also delivered one locally approved clipboard value
through pinned OpenSSH while video was paused. The pending framebuffer
request stayed silent through local redraw and clipboard replay. Local
Resume returned that request, and the next stable frame matched the local
display pixel for pixel. Lock closed the viewer while SSH stayed connected.
[Graphical paused video and clipboard qualification](remote-screen-sharing.md#graphical-openssh-clipboard-during-video-pause-qualification)

One-shot audio playback reached the emulated active-seat output on both
architectures, using VirtIO sound on AArch64 and Intel HDA on x86-64. The
guest checks rejected another UID and captured both a completed tone and
early cancellation of a separate clip. Compositor tests exercised the managed
session consent controls. [Audio clip and verification](remote-screen-sharing.md#play-one-audio-clip)

Graphical runs sent audio from the host through packaged OpenSSH on AArch64
with VirtIO sound and x86-64 with Intel HDA. The active desktop approved the
clip, a second UID was denied, and each recording contained exactly the
approved 12,000 stereo frames. Locking revoked a second grant and closed
RFB while SSH stayed connected.
[AArch64 SSH audio](../tests/remote-screen-sharing/ssh/README.md#one-shot-viewer-audio) · [x86-64 SSH audio](../tests/remote-screen-sharing/ssh/README.md#x86-64-graphical-audio-qualification)

Both graphical guests also stopped a clip that was already playing when the
desktop locked. The capture contained the clip's prefix and zero frames from
its final tone. The upload and RFB connections closed while SSH stayed
connected. Separate guest runs verified playback stops on sender disconnect
and a fresh local grant can play a full clip.
[In-flight audio qualification](../tests/remote-screen-sharing/ssh/README.md#in-flight-audio-revocation-qualification)

The diagnostics and process-inspection guest scenarios passed on both
architectures. They checked an authorized pipe-blocked process and thread,
a stopped process, and refusal for an exited, foreign-owned or non-dumpable
task. The snapshot and aggregate export checks verified their respective
privacy boundaries. [Diagnostic verification](system-diagnostics.md#verification)

Both guest architectures matched the boot UUID across the journal and the
two kernel security rings, preserved it through a clock step, and filtered
earlier and untagged records. The aggregate export omitted the UUID. Two
fresh AArch64 boots returned different identifiers.
[Boot identity qualification](system-diagnostics.md#boot-identity-qualification)

Both guest architectures streamed new JSON records into a pipe before the
commands exited. Root followed the current-boot system journal and UID 1000
followed its session through `vinix-admin`. The ordinary account was denied
system scope. Native tests verified journal rotation and retention-gap
handling. [Live journal qualification](system-diagnostics.md#live-journal-qualification)

`vinix-diagnostics follow SECONDS --include-retained` streams the bounded journal
snapshot before following new records from the same position. Both guest
architectures verified the order and system journal permissions. Native
checks covered writes during replay and journal rotation.
[Journal replay qualification](system-diagnostics.md#journal-replay-qualification)

`vinix-diagnostics tail N` selects up to 256 of the most recent matching
private journal records and emits them in journal order. Native tests
covered filtering across both retained files, bounded reads and ordinary
account scope. The x86-64 guest also checked exact system and session tail
results and enforced root access to the system journal.
[Retained journal tail qualification](system-diagnostics.md#retained-journal-tail-qualification)

`vinix-admin diagnostics tail N` exposes the bounded tail in administrator
help. Both guest architectures returned the expected default journal for
root and UID 1000, and refused invalid counts and a scope override.
[Administrative journal tail qualification](system-diagnostics.md#administrative-journal-tail-qualification)

`vinix-diagnostics boots` lists retained boot UUIDs and record counts in
the caller's journal. Both guest architectures checked the rotated and
active files, untagged records and the root-only system scope.
[Retained boot inventory qualification](system-diagnostics.md#retained-boot-inventory-qualification)

`vinix-diagnostics boots` accepts exact kind and component filters across
both retained files. `vinix-admin diagnostics boots` lists the caller's
retained boots with the default journal scope. Both guest architectures
verified exact matching counts, legacy records, discoverable help and the
ordinary account's system-journal boundary.
[Filtered boot inventory qualification](system-diagnostics.md#filtered-boot-inventory-qualification)

Kind and component selection passed on each guest architecture. The
filters combined with the boot UUID in snapshots and live follow, while
aggregate export kept its count-only schema and existing permissions.
[Journal filter qualification](system-diagnostics.md#journal-filter-qualification)

`vinix-diagnostics export --component NAME` counts matching events without
including the selected component name or private record fields. Both guests
verified exact matching across retained files, combined filters and the
ordinary account's journal permissions.
[Component-filtered export qualification](system-diagnostics.md#component-filtered-export-qualification)

`vinix-diagnostics export --last N` counts up to 256 recent matching records
across both retained files. `vinix-admin diagnostics export-last N` uses the
caller's default journal. Both guest architectures checked filtering, exact
count-only output and the system-journal permission boundary.
[Recent journal export qualification](system-diagnostics.md#recent-journal-export-qualification)

`vinix-diagnostics show`, `tail` and `export` can select the latest retained
boot other than the running boot with `--previous-boot`. Selection and
filtering share one retained snapshot. Count-only export keeps the selected
boot identifier private. Both guest architectures verified default root and
ordinary account scope and the response when no earlier boot is retained.
[Previous-boot selection qualification](system-diagnostics.md#previous-boot-selection-qualification)

`vinix-diagnostics compare-boots` returns counts and signed deltas by event
kind from one retained snapshot of the caller's journal. Both architectures
verified the kind and component filters, the distinction between an absent
boot and an empty match set, and the root-only system journal boundary.
[Boot comparison qualification](system-diagnostics.md#boot-comparison-qualification)

`vinix-diagnostics compare-boots` can also apply the same inclusive uptime
window to both boots. `vinix-admin diagnostics compare-boots` compares all
retained events in the caller's default journal. Both guest architectures
checked inclusive boundaries, empty windows and ordinary account access.
[Boot comparison uptime qualification](system-diagnostics.md#boot-comparison-uptime-qualification)

`vinix-diagnostics compare-boots --current-vs-previous` selects both boots in
one retained journal snapshot before applying event and uptime filters. The
result keeps the existing count-only fields and caller scope. Native checks
covered intervening appends and rotation. AArch64 and x86-64 QEMU guests
compared the automatic output byte for byte with the explicit UUID command.
[Automatic boot comparison qualification](system-diagnostics.md#automatic-boot-comparison-qualification)

`vinix-admin diagnostics retention` reports the file size limit and counts
for the current and rotated private journal files. Both guest architectures
distinguished absent files, valid records, ignored lines and incomplete
bytes, and verified the caller's system or session scope.
[Journal retention report qualification](system-diagnostics.md#journal-retention-report-qualification)

`vinix-diagnostics boot-status` reports the last recorded desktop startup
outcome for a selected boot. It keeps deadline and console-probe counts if
the first frame arrives late. AArch64 and x86-64 guests exercised the real
console transition and checked the private system journal boundary.
[Recorded boot probe qualification](system-diagnostics.md#recorded-boot-probe-qualification)

`vinix-admin diagnostics compare-boot-status` compares the current and
previous desktop boot probe outcomes from one retained system journal
snapshot. It reports a first-frame timing difference when both boots have
a valid ready outcome.
[Boot probe comparison qualification](system-diagnostics.md#boot-probe-comparison-qualification)

`vinix-admin diagnostics boot-status-history N` reports outcomes for up to 32
recent boots from one system journal snapshot. The AArch64 and x86-64 QEMU
fixtures checked ordering and root-only access to the boot UUIDs and probe
summaries. The native fixture checked an append and rotation after the
snapshot opened.
[Boot probe history qualification](system-diagnostics.md#boot-probe-history-qualification)

`vinix-diagnostics export-boot-status N` counts the outcomes and missed
checks of recent retained boots from one system journal snapshot. Native
tests verified the fixed count-only schema and both QEMU guest architectures
verified root-only access through the diagnostics and administrator commands.
[Boot outcome count export qualification](system-diagnostics.md#boot-outcome-count-export-qualification)

Both guest architectures also observed a blocked process and thread over
time. They rejected a foreign-owned process and returned no partial report
when the target disabled dumpability after the first sample. Journal export
remained unchanged. [Task observation qualification](system-diagnostics.md#task-observation-qualification)

`vinix-admin diagnostics process-threads-json PID` lists up to 128 threads
for a caller-inspectable process, with scheduling states and available
syscall numbers. Both guest architectures checked an actual blocked worker,
its removal after joining, caller permissions and mount substitution.
[Process thread inventory qualification](system-diagnostics.md#process-thread-inventory-qualification)

`vinix-diagnostics observe-summary` reports scheduling-state counts and the
longest run of consecutive sleeping samples at one syscall. Both guest
architectures verified process and thread sampling, empty standard output
when access was revoked during collection, and caller-scoped access through
`vinix-admin diagnostics observe-summary`.
[Count-only task observation qualification](system-diagnostics.md#count-only-task-observation-qualification)

`vinix-admin diagnostics observe-threads-summary PID SECONDS` reports
scheduling counts and repeated waits across one process's threads. The
collector pins each thread for the interval and withholds the aggregate
when a thread exits or permission changes. The report contains no task
identifiers or syscall numbers.
[Count-only thread group observation qualification](system-diagnostics.md#count-only-thread-group-observation-qualification)

`vinix-admin diagnostics process-page-faults-json PID` and
`process-page-faults-delta-json PID SECONDS` report minor and major faults
for the same verified live process. Both guest architectures matched the
kernel counters for an ordinary worker and refused reports after exit,
revoked access, and procfs substitution.
[Process page-fault report qualification](system-diagnostics.md#process-page-fault-report-qualification)

`vinix-diagnostics process-cpu-json` reports user and system CPU time for an
authorized live process. `process-cpu-delta-json` reports increases during an
interval. The direct commands and `vinix-admin diagnostics` use the same
protected process snapshot and withhold output after exit or revoked access.
[Process CPU diagnostics qualification](system-diagnostics.md#process-cpu-diagnostics-qualification)

`vinix-diagnostics process-resident-json` reports resident bytes for an
authorized live process. `process-resident-delta-json` reports both samples,
their signed difference and elapsed time. Both QEMU architectures matched
growth and release to the kernel's resident page count and withheld output
when inspection access was revoked.
[Process resident memory qualification](system-diagnostics.md#process-resident-memory-qualification)

`vinix-admin diagnostics process-io-json PID` reports cumulative byte and
event counters for an accessible live process. Both QEMU architectures
matched the protected procfs counters and refused a foreign, non-dumpable or
exited process. The physical M1 matched all eight counters over pinned SSH
as UID 1000 and refused the root process.
[Per-process I/O qualification](system-diagnostics.md#per-process-io-qualification)

`vinix-admin diagnostics process-io-delta-json PID SECONDS` measures changes
in the same process's counters over a bounded interval. Both QEMU
architectures matched all eight changes to procfs and returned no report
after access was revoked between samples. The physical M1 matched all eight
changes over a four-second sample as UID 1000.
[Per-process I/O interval qualification](system-diagnostics.md#per-process-io-interval-qualification)

`vinix-admin diagnostics memory-json` reads live RAM, swap, and kernel
pressure counters under the caller's credentials. Both QEMU architectures
checked the report against `/proc/meminfo` as root and an ordinary user.
The output omits unavailable fields and preserves reported zeroes.
[Live memory report qualification](system-diagnostics.md#live-memory-report-qualification)

`vinix-admin diagnostics cpu-json SECONDS` measures system and per-CPU
utilization under the caller's credentials. Two guest architectures
verified a worker pinned to CPU 0 and matched the reported CPU IDs to
the kernel's inventory.
[Live CPU utilization qualification](system-diagnostics.md#live-cpu-utilization-qualification)

`vinix-admin diagnostics system-io-json SECONDS` reports system-wide disk
and INET payload changes over a bounded interval. Both QEMU architectures
accounted for completed scratch-disk reads and writes and loopback payloads.
The physical M1's ordinary-account sample fit the raw procfs bounds.
[System I/O interval qualification](system-diagnostics.md#system-io-interval-qualification)

`vinix-admin diagnostics process-exits-json` reads final resource counters
for recent process exits visible to the caller. Both guest architectures
checked successful, nonzero and signal exits against the kernel table, and
verified that an ordinary account cannot see foreign or non-dumpable exits.
[Final process exit counters qualification](system-diagnostics.md#final-process-exit-counters-qualification)

`vinix-admin diagnostics export-process-exits` reports aggregate outcomes
and resource use from exits visible to the caller. Both QEMU architectures
matched the export to the caller's retained records and verified an
inclusive uptime window that selected one loopback worker.
[Aggregate process exit qualification](system-diagnostics.md#aggregate-process-exit-qualification)

`vinix-admin diagnostics process-group-json PID` reports verified cgroup
counts and resource controls for a caller-inspectable process. Both QEMU
architectures checked direct and subtree process counts, a real CPU quota,
ordinary-user scope and refusal of substituted cgroup files.
[Process resource group qualification](system-diagnostics.md#process-resource-group-qualification)

`vinix-admin diagnostics process-group-placement-json PID` reports the
group's configured and effective CPU and memory-node lists and its
available and enabled controllers. Both guest architectures checked
inherited placement, controller changes and omission of individually
substituted controls while other verified fields stayed readable.
[Process group placement qualification](system-diagnostics.md#process-group-placement-qualification)

`vinix-admin diagnostics process-group-memory-json PID` reports charged and
peak memory, swap usage and limits, and the OOM policy for an inspectable
process group. Both guest architectures checked the limits and policy and
omitted values from substituted controls. Older kernels without the peak
field can still report the other verified values.
[Process group memory qualification](system-diagnostics.md#process-group-memory-qualification)

`vinix-admin diagnostics process-group-topology-json PID` reports descendant
groups, topology limits, subtree population, and the local and effective
freeze state. Both guest architectures verified an empty descendant, a zero
limit, inherited freeze, and omission of substituted fields under the
caller's process-inspection permissions.
[Process group topology qualification](system-diagnostics.md#process-group-topology-qualification)

`vinix-admin diagnostics process-group-io-limits-json PID` reports the
local disk bandwidth and operation-rate limits for each verified device.
Both guests checked per-device values, a verified empty child control,
same-device mount substitutions, and the caller's process-inspection scope.
[Process group I/O limits qualification](system-diagnostics.md#process-group-io-limits-qualification)

`vinix-admin diagnostics process-group-delta-json PID SECONDS` measures
CPU, task quota denials and completed disk changes for a verified cgroup.
The guest fixture ran a CPU and block workload in a descendant group and
verified that moving the target during measurement withheld the report.
[Process resource group interval qualification](system-diagnostics.md#process-resource-group-interval-qualification)

The single-snapshot and interval cgroup reports also include verified
memory threshold, swap limit, and CPU and I/O throttle event counts. Both
guest architectures checked that a descendant workload's memory pressure
matches the interval count and that a substituted pressure control is omitted.
[Process group pressure event qualification](system-diagnostics.md#process-group-pressure-event-qualification)

`vinix-diagnostics wait-process-group-pressure PID SECONDS` waits on one
verified cgroup pressure descriptor and returns a changed snapshot or a
timeout. Both QEMU architectures checked a real task quota notification,
an idle wait, and refusal after a group move or pressure-file substitution.
[Process group pressure wait qualification](system-diagnostics.md#process-group-pressure-wait-qualification)

`vinix-diagnostics observe-process-group-pressure` collects up to 32 observed
cgroup pressure updates from a single verified open file. It reports the
initial snapshot and elapsed times, and returns a batch at the update limit
or deadline. Both pressure commands are available through `vinix-admin`
under the caller's process-inspection permissions.
[Pressure observation qualification](system-diagnostics.md#process-group-pressure-observation-qualification)

`observe-process-group-pressure-for` restricts the reported updates to one
resource. The observer acknowledges unrelated notifications without using
the update limit or extending the deadline.
[Pressure resource filter qualification](system-diagnostics.md#process-group-pressure-filter-qualification)

`vinix-diagnostics export-process-group-pressure` reports the stop status and
counts of observed updates, including counts by resource. Both QEMU guests
verified the count-only schema and caller permissions, including through the
`vinix-admin diagnostics` wrapper.
[Pressure count export qualification](system-diagnostics.md#process-group-pressure-count-export-qualification)

`vinix-diagnostics export-timeline` counts journal events by kind in bounded
uptime buckets for one boot. Both guest architectures verified bucket
boundaries and session-journal permissions. The report omits boot and
component identifiers, individual event times, process IDs, and numeric
event details.
[Count-only timeline qualification](system-diagnostics.md#count-only-timeline-qualification)

`vinix-diagnostics compare-timelines` reports event counts and signed changes
in corresponding uptime intervals for two retained boots. The administrator
CLI can compare or export timelines using the caller's journal. Both guest
architectures checked exact bucket counts, journal permissions, and refusal
of a missing boot. Native tests also checked rotation during a comparison.
[Timeline comparison qualification](system-diagnostics.md#timeline-comparison-qualification)

Both architectures passed optional user-stack observations for a blocked
process and thread. The sampled frames matched the pinned procfs reader,
and permission revocation after the first sample suppressed the entire
report. The ordinary observation still omits frames.
[Stack observation qualification](system-diagnostics.md#stack-observation-qualification)

Production session brokers on both guest architectures reported two
scheduled backoffs and an exhausted restart budget after three actual
spawn failures. Native tests also verified budget exhaustion after long
machine uptime and recovery after a minute of service runtime. The export
kept only aggregate counts.
[Service restart qualification](../tests/session-services/README.md#restart-budget-qualification)

The desktop owner can read an escaped tail for a registered service using
`vinix-admin services logs NAME LINES`. Both QEMU architectures checked the
ordinary user's command and refusal for an unsafe log mode or a removed
service. Native checks verified zero retained bytes across
100 requests.
[Private service log qualification](../tests/session-services/README.md#private-service-log-qualification)

`vinix-admin services wait-json NAME STATE SECONDS` waits for a named service
state in the caller's broker and reports the observed status or a bounded
timeout. Both QEMU guests exercised a real transition to running as UID 1000
and returned the last observed state after an unmatched deadline.
[Service state wait qualification](../tests/session-services/README.md#service-state-wait-qualification)

`vinix-admin services status-json` reports the caller's desktop service states,
PIDs, configured enable flags and current run requests. AArch64 and x86-64
QEMU guests checked live and stopped services and matched the direct command
byte for byte. Root and a second ordinary UID received no status from the
service owner's broker. Over pinned SSH, the direct command on the physical
M1 returned an empty services array that matched its text status.
[Service status JSON qualification](../tests/accounts/README.md#service-status-json-qualification)

`vinix-admin services logs-json` reads a private service tail through the
same-account broker. The byte-limit flag stays separate from the service's
escaped text. The guest checks cover the existing text command, the JSON
alias, and refusal across account boundaries.
[Service log JSON qualification](../tests/accounts/README.md#service-log-json-qualification)

`vinix-admin services export-log-counts` reports the line count and clipping
flag for a private service tail. The same-account session broker sends only
the summary to the CLI.
[Service log count qualification](../tests/accounts/README.md#service-log-count-qualification)

`vinix-admin services status-detail-json` reports the current restart budget,
remaining backoff and last service outcome through the same-account broker.
Both guest architectures verified an actual service exit and refused the
detailed report across accounts.
[Detailed service status qualification](../tests/accounts/README.md#detailed-service-status-qualification)

`vinix-admin services dependencies-json NAME` shows the state and readiness
of a desktop service's direct providers through the same-account broker. A
provider's readiness includes the state of its own prerequisites. Both guest
architectures verified recovery after a stopped prerequisite starts, and
denial across accounts.
[Service dependency qualification](../tests/accounts/README.md#service-dependency-qualification)

`vinix-admin services restart NAME` lets an ordinary user authenticate a
restart in their running desktop session. Native tests verified dependency
ordering and that a subsequent stop can cancel the queued restart. Both QEMU
architectures verified new PIDs for a three-service chain, an unchanged saved
registry, and audit records for successful and refused requests.
[Authenticated service restart qualification](../tests/accounts/README.md#authenticated-service-restart-qualification)

The AArch64 and x86-64 diagnostics guests also ran the explicit user-stack
command for a blocked process and thread. The reports matched the kernel's
address list, access to foreign and non-dumpable tasks was refused, and the
aggregate export stayed unchanged. [Stack sampling verification](system-diagnostics.md#verification)

Both architectures also passed tests for retained signal deaths and nonzero
exits. The report used the existing process-inspection checks to exclude
foreign and non-dumpable tasks, and journal export stayed private.
[Retained failure reports](system-diagnostics.md#review-recent-process-failures)

`vinix-admin diagnostics export-failures` reports shareable counts of
permitted process failures from the current boot. Both guest architectures
verified UID isolation and a direct-command export that selects a single
signal with inclusive uptime bounds.
[Process failure export qualification](system-diagnostics.md#process-failure-export-qualification)

Both guest architectures captured a real faulting user instruction and
matched it to the exit accounting identity. A non-dumpable fault and a
signal sent asynchronously produced no crash stack. Cross-UID checks passed
and the address list stayed out of the diagnostic export.
[Retained crash stacks](system-diagnostics.md#read-retained-user-crash-stacks)

`vinix-admin diagnostics export-crashes` reports retained crash samples by
signal for the caller. The direct command also accepts an inclusive uptime
window. The guest scenarios verified the exact counts, including eligible
seccomp process kills, without exporting process identifiers, timestamps or
addresses.
[Crash export qualification](system-diagnostics.md#user-crash-export-qualification)

The offline symbolizer resolved an actual pipe-blocked PIE frame captured
on each architecture. Its report used the executable map's file offset
and the pinned ELF function range. Altered inputs failed their digest checks.
[Symbolization qualification](user-stack-symbolization.md#qualification)

On AArch64 and x86-64, the same production collector captured two stacks
from one blocked task. The workstation resolved both from the complete
observation, preserved their order and times, and matched the standalone
DWARF source locations under the same map and ELF pins.
[Task observation qualification](user-stack-symbolization.md#task-observation-qualification)

Both diagnostics guests checked inclusive uptime bounds, same-uptime records
from a previous boot, malformed options, aggregate export, and the ordinary
account's system-journal boundary.
[Uptime window qualification](system-diagnostics.md#uptime-window-qualification)

Both guests selected an exact previous boot UUID from the rotated log using
the same inclusive uptime bounds. The tests verified count-only export,
refusal of conflicting selectors, and the ordinary account's system-journal
boundary.
[Retained boot filter qualification](system-diagnostics.md#retained-boot-filter-qualification)

The hosted X11 checks exercised exit statuses and the bridge's XSync
acknowledgement under desktop sanitizers. Native AArch64 and x86-64 guest
fixtures used the real bridge, Xvfb and `xclock` with a diagnostic entry
point into the desktop launcher. They observed one timeout while Xvfb was
stopped, recovery after resume, a correctly attributed `xclock` crash,
private-surface cleanup, and redacted export.
[Hosted X11 guest qualification](../tests/wine-host/README.md#native-guest-diagnostics)

The EWMH ping fixture passed on both guest architectures. It exercised a
valid reply, mismatched timestamp, one client-only timeout, recovery, window
replacement, and a temporary X server stop during the probe.
[Hosted application responsiveness](../tests/wine-host/README.md#hosted-application-responsiveness)

The Activity Monitor history changes passed 74 integrated host checks and
the AArch64 build published to the local guest-sync store. The tests cover
the history window, permission checks, clear and disable, and a second app
instance. [Activity Monitor verification](../tests/activity-monitor/README.md)

Activity Monitor History reports event wakeups and dispatches from idle
per second using adjacent verified samples of the same process. Native
checks covered idle zeroes and unavailable readings. Both guest
architectures verified the scheduler counters and caller permissions. An
isolated AArch64 desktop installed and verified the published app.
[Wakeup and idle dispatch rate qualification](../tests/activity-monitor/README.md#wakeup-and-idle-dispatch-rate-qualification)

Activity Monitor History shows per-process completed disk read and write
rates from adjacent verified samples. The rates distinguish idle zeroes from
unavailable counters and remain in the retained live history after exit.
Both guest architectures verified process-attributed I/O and caller scope.
An isolated AArch64 desktop installed and verified the published app.
[Process disk rate qualification](../tests/activity-monitor/README.md#process-disk-rate-qualification)

Activity Monitor History reports per-process received and sent INET payload
rates from adjacent verified samples. Both QEMU architectures matched the
payload transfer and idle counters under the ordinary process identity. An
isolated AArch64 desktop installed and verified the published app.
[Process network rate qualification](../tests/activity-monitor/README.md#process-network-rate-qualification)

Activity Monitor History reports minor and major page faults per second from
adjacent live samples with verified process identity. Both guest architectures
observed minor faults from new anonymous pages and zero major faults in the
same workload. Native tests covered missing counters, resets, exit and PID reuse.
An isolated AArch64 desktop installed and verified the published app.
[Process page-fault rate qualification](../tests/activity-monitor/README.md#process-page-fault-rate-qualification)

Activity Monitor History shows user and system CPU time separately for
verified process samples. Both guest architectures checked the split
against procfs and process resource usage after a sibling thread ran
user code and issued system calls under an ordinary account. An isolated
AArch64 desktop installed and verified the published app.
[Process CPU time split qualification](../tests/activity-monitor/README.md#process-cpu-time-split-qualification)

Activity Monitor History also shows separate user and system utilization
rates since the previous verified sample. Both guest architectures checked
active CPU usage and a blocked process's zero rates. An isolated AArch64
desktop installed and verified the app published by the normal hook.
[Process CPU utilization qualification](../tests/activity-monitor/README.md#process-cpu-utilization-qualification)

Activity Monitor History shows GPU engine use between two verified samples
of the same process. The value can exceed 100% when work overlaps across
engines. Native fixtures checked positive rates and resets. Both guest
architectures verified unavailable counters, and an isolated AArch64
desktop installed the exact app build.
[Process GPU engine usage qualification](../tests/activity-monitor/README.md#process-gpu-engine-usage-qualification)

Activity Monitor History preserves completed intervals when an observation
fails or the sampling clock goes backward. A native regression reproduced a
rate calculated across a failed observation in the previous build and
verified the gap in the new one. Both guest process-table checks passed.
An isolated AArch64 desktop installed the build, and the shared package
server returned the same executable and version.
[History sampling gap qualification](../tests/activity-monitor/README.md#history-sampling-gap-qualification)

Activity Monitor's private text report includes the verified History rates.
Native tests checked measured zeroes, gaps after missed observations, and
completed intervals after process exit. The report uses the same rate
formatting as the inspector.
[History rate report qualification](../tests/activity-monitor/README.md#history-rate-report-qualification)

Activity Monitor History shows signed resident-memory changes between adjacent
verified samples of the same process. It leaves gaps across missed or paused
observations and preserves completed changes after exit. The private process
report includes the changes. The shareable rates report keeps its original
fields.
[Resident memory change qualification](../tests/activity-monitor/README.md#resident-memory-change-qualification)

History also offers **Save rates**. The mode-0600 report keeps relative
sample times and verified rates and omits process identities and raw
diagnostics. Native tests checked the filename, measured zeroes, gaps,
and file permissions on replacement. An isolated AArch64 desktop
installed the matching build served by the shared package endpoint.
[Shareable History rates qualification](../tests/activity-monitor/README.md#shareable-history-rates-qualification)

The Activity Monitor inspector shows the live process's out-of-memory
adjustment after verifying its accounting identity. A real zero is distinct
from an unavailable value. Both guest architectures checked the kernel value
at zero and at the signed bounds, including access by an ordinary user to
its own setting. An isolated AArch64 desktop installed the exact build
published by the normal app hook.
[Process OOM adjustment qualification](../tests/activity-monitor/README.md#process-oom-adjustment-qualification)

The Activity Monitor Files inspector shows the selected live process's soft
and hard open-file limits. Both guest architectures matched finite values
to `getrlimit` for root and an ordinary user, then read a live ordinary
process's zero limits under the same verified accounting identity.
[Open-file limits qualification](../tests/activity-monitor/README.md#open-file-limits-qualification)

The Activity Monitor Files inspector shows the verified filesystem UID and
GID and file creation mask. Both QEMU architectures checked filesystem IDs
that differed from the other identity fields, genuine zero masks, and
protected access for ordinary callers. An isolated AArch64 desktop verified
installation of the exact published build.
[Filesystem credential qualification](../tests/activity-monitor/README.md#filesystem-credential-qualification)

The Activity Monitor Memory inspector shows the verified process's locked
memory and the soft and hard locked-memory and address-space limits. Both
guest architectures matched the limits to `getrlimit` and observed a live
ordinary process's locked memory rise and return to zero.
[Process memory limits qualification](../tests/activity-monitor/README.md#process-memory-limits-qualification)

The Activity Monitor Memory inspector shows verified minor and major page
faults for the selected live process. Both guest architectures matched the
process totals to raw kernel counters, including faults from a sibling thread
and excluding reaped children's faults. Ordinary callers were denied the
protected counters of a foreign process. An isolated AArch64 desktop installed
the exact binary published through the normal app hook.
[Process page fault qualification](../tests/activity-monitor/README.md#process-page-fault-qualification)

The Activity Monitor Overview inspector shows the verified process's
no-new-privileges state, seccomp mode and installed filter count. Both guest
architectures checked disabled and strict seccomp modes and an ordinary
process with two installed filters.
[Process security qualification](../tests/activity-monitor/README.md#process-security-qualification)

The Activity Monitor Overview inspector displays verified Linux capability
masks for the selected leader. Both guest architectures checked a live
capability drop, reported zero masks, and enforced foreign-process denial.
An isolated AArch64 desktop installed the exact build published through the
normal app hook.
[Process capability qualification](../tests/activity-monitor/README.md#process-capability-qualification)

The Activity Monitor Overview inspector shows the selected process leader's
CPU affinity under the existing process-inspection permissions and accounting
identity checks. Both guests matched the affinity data to the kernel's mask
and checked denial for a foreign process. The x86-64 guest also checked a
narrowed mask.
[Leader CPU affinity qualification](../tests/activity-monitor/README.md#leader-cpu-affinity-qualification)

The Activity Monitor Overview inspector shows the verified process leader's
scheduling policy, nice value and real-time priority. Both QEMU architectures
observed live scheduling changes and checked denial for a foreign process.
An isolated AArch64 desktop installed the published build and verified its
checksum, version, ownership, and mode.
[Leader scheduling qualification](../tests/activity-monitor/README.md#leader-scheduling-qualification)

The Groups view passed 77 integrated host checks and four heap lifetime
checks, including repeated sampling and drawing with zero retained bytes.
The cases cover full cgroup paths, unavailable accounting, and changing
process identities and group membership. The AArch64 app built and published
to the local guest-sync store. [Groups verification](../tests/activity-monitor/README.md#groups)

The wider Activity runner passed after its fixtures released their owned
Startup Apps and preferences objects. It checked 77 integration cases,
four Activity lifetime cases, six Resources and Startup Apps heap cases,
and five preferences and history heap cases. [Activity Monitor verification](../tests/activity-monitor/README.md)

The session broker collected opt-in resource checkpoints every 15 seconds
under UID 1000 with Activity Monitor closed on both architectures. It stopped
when its desktop control connection closed. The host fixture also checked
handoff to the app, disabling retention, and zero retained bytes across 64 writes.
[Background resource history qualification](../tests/activity-monitor/README.md#private-resource-history)

Both architectures counted idle scheduler dispatches after 16 sleeps and
kept the counter steady across 128 runnable-process handoffs. The fixture
also checked fresh fork counters and cross-UID refusal. Generated code
confirmed the new hot path uses no allocations.
[Idle dispatch accounting](../tests/activity-monitor/README.md#idle-dispatch-qualification)

The cgroup process-count fixture passed on AArch64 and x86-64. It checked
hierarchical counts, migration and rollback, fork and exit, multiple threads,
PID namespace visibility and a descriptor outside the reader's cgroup
namespace. Repeated reads left each measured slab class flat after warmup.
[Cgroup process-count qualification](../tests/resource-groups/process-counts/qualification.md)

Activity Monitor used the verified count descriptor in the Groups view and
labeled sampled fallbacks. Host tests covered identity mismatch and repeated
sampling and drawing with zero retained bytes. Both QEMU architectures
checked the descriptor identity across migration and namespace boundaries.
The AArch64 app built and published to the guest-sync store.
[Activity Monitor live group counts](../tests/activity-monitor/README.md#live-group-count-qualification)

The Groups view shows how many live groups descend from the selected
cgroup. Both guest architectures checked the count as groups were created
and removed, read it from an ordinary account's cgroup namespace, and
refused a same-device substituted file. Native Activity Monitor tests
checked measured zero and unavailable values. The AArch64 graphics guest
installed the exact build published by the standard sync hook.
[Activity Monitor descendant group qualification](../tests/activity-monitor/README.md#group-descendant-count-qualification)

The Groups view also reports configured limits on descendant count and
nesting depth. Both guest architectures checked that the limits block group
creation, and that ordinary accounts can read them in their cgroup
namespace. The verified reader refused mounted substitutes independently.
The AArch64 graphics guest installed the exact build published by the
standard sync hook.
[Activity Monitor topology limits qualification](../tests/activity-monitor/README.md#group-topology-limits-qualification)

Activity Monitor displays each group's verified local freeze setting. The
guest fixtures on both architectures distinguished an enabled setting, a
cleared setting and a descendant frozen through its ancestor while its own
setting stayed off. The AArch64 graphics guest installed the exact build
published by the standard sync hook.
[Activity Monitor local freeze qualification](../tests/activity-monitor/README.md#group-local-freeze-qualification)

The Groups view shows effective freeze alongside the local setting. An
ancestor can freeze a group whose local setting is off. Activity Monitor
reads the effective state during its normal refresh when the freeze fields
are visible. Both guest architectures verified inherited freeze, thaw,
ordinary namespace access and refusal of a mounted substitute. An isolated
AArch64 production desktop installed the exact published build.
[Activity Monitor effective freeze qualification](../tests/activity-monitor/README.md#group-effective-freeze-qualification)

Activity Monitor shows whether a verified group or its descendants contain
tasks. Population and effective freeze share one verified
`cgroup.events` snapshot. The guest fixtures checked population through a
child's migration and an ordinary account's cgroup namespace root.
An isolated AArch64 desktop guest installed the exact hook-published build
through the normal sync helper.
[Activity Monitor group population qualification](../tests/activity-monitor/README.md#group-population-qualification) · [Live installation qualification](../tests/activity-monitor/live-sync/README.md#group-population-build)

Activity Monitor shows the verified controllers available to each cgroup
and the controllers it enables for children. Both guest architectures
checked delegation, revocation, ordinary namespace-root access, and
refusal of substituted control files.
An isolated AArch64 desktop installed the exact hook-published build.
[Activity Monitor group controller lists qualification](../tests/activity-monitor/README.md#group-controller-lists-qualification) · [Live installation qualification](../tests/activity-monitor/live-sync/README.md#group-controller-lists-build)

Activity Monitor shows the verified effective CPU and memory-node ID lists for
each displayed group. The values include inherited settings and describe what
the kernel reports. Current Vinix scheduler and NUMA placement can differ.
Both guest architectures checked the inherited lists and refusal of substitute
controls. An isolated AArch64 desktop installed the exact published build.
[Activity Monitor effective cpuset qualification](../tests/activity-monitor/README.md#effective-cpuset-qualification)

Activity Monitor also shows each group's configured CPU and memory-node
sets. It labels an unset local selection as inherited and distinguishes
an explicit ID zero from an unavailable control. Both guest architectures
checked the configured and effective values. The isolated AArch64 desktop
installed the exact published app.
[Activity Monitor configured cpuset qualification](../tests/activity-monitor/README.md#configured-cpuset-qualification)

Both guests verified hierarchical CPU time through the kernel cgroup
controller, including CPU use retained after a descendant exited. The
descriptor checks refused a mounted substitute for the statistic. The
Activity Monitor fixture checked live labels and the sampled fallback.
The host suite passed 81 integration and 16 lifetime cases, and the
AArch64 app built and published through the standard hook.
[Activity Monitor group CPU qualification](../tests/activity-monitor/README.md#group-cpu-time-qualification)

Activity Monitor reports interval CPU utilization from consecutive verified
hierarchical CPU time samples for the same group. A group using multiple
cores can exceed 100%. Both QEMU architectures measured positive usage
after a worker exited and zero during a subsequent idle leaf interval.
An AArch64 production-desktop guest installed the exact build from the
host package server and verified the installed binary and version.
[Activity Monitor group CPU utilization qualification](../tests/activity-monitor/README.md#group-cpu-utilization-qualification)

The Groups view also reports user and system CPU time from the same
verified `cpu.stat` snapshot. Both guest architectures verified that the
leaf and its ancestor retain both counters after the worker exits and that
an ordinary account can read the values at its cgroup namespace root.
[Activity Monitor user and system CPU time qualification](../tests/activity-monitor/README.md#group-user-and-system-cpu-time-qualification)

The verified Groups view also shows scheduled CPU throttle time from
`cpu.stat`. AArch64 and x86-64 guests exhausted a group quota and verified
that the accumulated scheduled wait time was still available after the
worker exited. The desktop fixture covered the optional counter and its
localized label. The standard hook published the AArch64 app.
[Activity Monitor group CPU throttle time](../tests/activity-monitor/README.md#group-cpu-throttle-time-qualification)

The Groups view also shows the verified CPU quota and period from `cpu.max`.
Both guest architectures checked finite and unlimited quotas and refusal of a
mounted substitute. Native desktop tests checked readback, missing and
malformed control data, and all six desktop languages. The standard hook
published the AArch64 app.
[Activity Monitor group CPU quota and period](../tests/activity-monitor/README.md#group-cpu-quota-and-period-qualification)

The Groups view reports the number of CPU accounting periods elapsed from
the verified `cpu.stat`. Both guest architectures checked measured zero,
growth under finite and unlimited quotas, and retention after the workload
exited and the quota was reconfigured. The AArch64 desktop guest verified
the exact published build after installing it in graphics mode.
[Activity Monitor CPU periods elapsed qualification](../tests/activity-monitor/README.md#group-cpu-periods-elapsed-qualification)

The Groups view reads hierarchical swap usage and the configured swap limit
from the verified cgroup. It displays zero and unlimited limits separately
from unavailable values. Both guest architectures charged anonymous pageout
to a leaf and its ancestor and checked limits and mounted substitute refusal.
The standard publisher replaced the AArch64 executable in the host sync
store. The package server returned the exact bytes and version marker.
[Activity Monitor group swap qualification](../tests/activity-monitor/README.md#group-swap-qualification)

The Groups view reports how many swap reservations each verified cgroup's
own limit denied. Both guest architectures checked independently limited
leaf and ancestor groups, persistence after the workers exited, ordinary
namespace-root reads, and refusal of a substituted pressure file. The
AArch64 graphics guest installed the exact published Activity Monitor build
through the standard sync helper.
[Activity Monitor swap limit denials qualification](../tests/activity-monitor/README.md#group-swap-limit-denials-qualification)

Both guests measured hierarchical memory charges as a descendant committed
anonymous pages and reclaimed them at exit. The fixture exercised ordinary
namespace-root access, rejected a mounted substitute and reused kernel pressure
slots across repeated reads. The host lifetime test measured zero retained
bytes after repeated live Groups sampling and drawing.
[Activity Monitor group memory qualification](../tests/activity-monitor/README.md#group-memory-charge-qualification)

The Groups view also reports charged anonymous memory and kernel reservations
from a verified `memory.stat`. It samples one eligible visible group per
refresh. Both guest architectures verified the breakdown under a held
anonymous workload, ordinary namespace access and refusal of a mounted
substitute. An isolated AArch64 production desktop installed the exact
published build.
[Activity Monitor charged memory breakdown qualification](../tests/activity-monitor/README.md#group-charged-memory-breakdown-qualification)

The Groups view also shows peak charged memory from the verified pressure
snapshot. Both guests measured memory growth and reclamation and checked
that the peak stayed available in the leaf and its ancestor after the
workload exited. UID 1000 read the peak at its real cgroup namespace root.
[Activity Monitor peak charged memory qualification](../tests/activity-monitor/README.md#group-peak-charged-memory-qualification)

The AArch64 desktop guest installed both published Activity Monitor builds
after entering graphics mode. The normal sync helper replaced the packaged
app, and the guest verified the published SHA-256 and version while retaining
the packaged desktop executable.
[Activity Monitor live installation qualification](../tests/activity-monitor/live-sync/README.md#qualification)

Activity Monitor reads `memory.high`, `memory.max` and their event counts
from the same verified pressure snapshot. Both guest architectures
exercised finite and unlimited limits, an actual high-threshold crossing,
and hard-limit enforcement.
[Group memory limit and event qualification](../tests/activity-monitor/README.md#group-memory-limit-and-event-qualification)

The Groups view shows each verified cgroup's OOM enforcement events and
the number of processes selected for termination. Both guests observed
one event with two targets under the whole-group policy, zeroes for the
unaffected ancestor and an ordinary namespace root, and refusal of a
mounted substitute. The standard publisher built the AArch64 app and
the host sync server returned its exact bytes and version marker.
[Activity Monitor group memory OOM qualification](../tests/activity-monitor/README.md#group-memory-oom-qualification)

The Groups view also shows the verified `memory.oom.group` policy. Both
guest architectures checked switching between process and whole-group
selection, an invalid value that preserved the policy, and a namespace
root read by UID 1000. The host package store served the exact AArch64
build with the new labels.
[Activity Monitor group OOM policy qualification](../tests/activity-monitor/README.md#group-oom-policy-qualification)

The Groups disk counters matched completed 4 KiB reads and writes on
separate emulated disks on each architecture, and ancestor and leaf totals
survived worker exit. The reader accepted a verified ordinary namespace
root and refused a mounted substitute. Repeated kernel reads left slab
counts flat, and repeated Groups draws retained zero desktop heap bytes.
The standard hook built and published the AArch64 app to the guest-sync store.
[Activity Monitor group disk qualification](../tests/activity-monitor/README.md#group-disk-io-qualification)

The Groups view reports read and write throughput from consecutive verified
`io.stat` byte totals for the same cgroup. It uses elapsed monotonic time and
establishes a new baseline after a counter reset or an unavailable sample.
Both guest architectures passed the dedicated throughput scenario. The
full process-counts scenario also passed on AArch64, and an isolated AArch64
desktop installed the exact published build.
[Activity Monitor group disk throughput qualification](../tests/activity-monitor/README.md#group-disk-throughput-qualification)

The Groups view also reads cumulative read and write operation counts
from the verified `io.stat`. Both guest architectures completed one read
and one write and measured the retained counts in the leaf and its ancestor
after worker exit. They also checked ordinary namespace-root reads and
mounted substitute refusal. The standard hook published the AArch64 app
and its live checksum matched the archived build.
[Activity Monitor disk operation counts](../tests/activity-monitor/README.md#group-disk-operation-count-qualification)

Activity Monitor reports disk reads and writes per second from consecutive
verified `io.stat` completion counts for the same cgroup. The AArch64 and
x86-64 guests checked completed operations in a measured interval and zero
on the following idle interval. An isolated AArch64 desktop installed the
exact build from the stock package sync server and verified its checksum.
[Activity Monitor disk operation rate qualification](../tests/activity-monitor/README.md#group-disk-operation-rate-qualification)

The Groups view shows the device with the most cumulative read bytes and
the one with the most cumulative written bytes. Both guests verified
distinct devices and retained the counters after a worker exited. An
isolated AArch64 desktop installed and verified the published app.
[Activity Monitor top disk device qualification](../tests/activity-monitor/README.md#group-top-disk-device-qualification)

The Groups view counts devices with finite local I/O limits from verified
`io.max`. Both guest architectures checked multiple limits on a device,
separate ancestor limits, a real ordinary namespace root and refusal of a
mounted substitute. The host package store served the verified AArch64
build.
[Activity Monitor disk limit coverage](../tests/activity-monitor/README.md#group-disk-limit-device-qualification)

The Groups view shows whether a cgroup has finite byte-rate limits,
operation-rate limits, or both. It uses the same verified `io.max` read as
the device count and distinguishes a verified configuration with no finite
limits from an unavailable control. Both guest architectures exercised
each available state and the ordinary user's cgroup namespace. An isolated
AArch64 production desktop installed the exact published build.
[Activity Monitor I/O limit types qualification](../tests/activity-monitor/README.md#group-disk-limit-types-qualification)

The Groups view also reports the verified controller's memory pressure and
cumulative CPU and disk throttle events. Both guests observed pressure rise
under `memory.high` and return to normal after the workload released memory.
CPU and disk throttle event counters increased under their respective limits.
[Activity Monitor group pressure qualification](../tests/activity-monitor/README.md#group-pressure-qualification)

The Groups view reads the verified cgroup's hierarchical task count and
configured limit. Both QEMU architectures exercised thread exit, finite and
unlimited limits, ordinary namespace-root reads and refusal of a mounted
substitute. The global root skips the task count to avoid a full PID-table
scan on each refresh.
[Activity Monitor group task and limit qualification](../tests/activity-monitor/README.md#group-task-and-limit-qualification)

Activity Monitor also shows the retained peak in the group's subtree and
the denials charged to that group's own task quota. Both QEMU architectures
verified peak retention after worker exit and denial attribution to the
limiting ancestor or leaf.
[Activity Monitor task peak and denial qualification](../tests/activity-monitor/README.md#group-task-peak-and-denial-qualification)

The Energy panel reports measured average CPU package power separately from
battery metrics. Host fixtures checked valid, stale and reset samples, and
both QEMU architectures checked the unavailable state. The AArch64 app was
rebuilt and published to the guest-sync store.
[Package power qualification](../tests/activity-monitor/README.md#package-power-qualification)

## Administration verification

The `admin` scenario in `tests/accounts/run` passed on AArch64 and x86_64. It
checked command discovery, argument arity, an ordinary account's read access and
denied mutation, authorized account and hostname changes, and audit attribution.
The admin command and account tools staged as static executables on both targets.
The command implementation is in revision `aa1e862a5`.

The test workspaces and their verified `.inventory.json` receipts are under
`~/.local/state/vinix`. Each receipt covers the complete workspace.

| Architecture | Workspace | Inventory SHA-256 |
| --- | --- | --- |
| x86_64 | `section18-admin-amd64` | `abf7d8415665e8d86f47adab7bfb3622284d545d13a98e59e1e7fc7f40f9e193` |
| AArch64 | `section18-admin-arm64-qualified` | `e07ce30e7ac480db6ed08cfc95b3ff2410706c3738356d8c3a5e3c428e9d60ab` |

`vinix-admin users list-json` reads human accounts in ascending UID pages
through the administrator authorization path. Both guest architectures
verified roles, password states, cursor handling, text compatibility, audit
attribution and ordinary-account denial.
[Account inventory qualification](../tests/accounts/README.md#account-inventory-qualification)

Revision `4fd6d3575` passed the account `admin` and `audit` scenarios on both
architectures. The installed daemon migrated an oversized legacy log, kept
the two slots private and continued to report to the kernel when the file
path was a substituted symlink. Host tests preserved all 800 records from
concurrent writers across rotation and exercised a hard-link refusal.
[Authentication audit qualification](../tests/accounts/README.md#authentication-audit-receipts)

`vinix-admin diagnostics export-auth-audit` reports only operation counts
from the two retained authentication log files. The reader uses the same
directory lock as rotation. Both guest architectures verified ordinary
account denial, administrator attribution, and refusal of an unsafe log.
[Authentication audit export qualification](administration.md#authentication-audit-export-qualification)

Both guests passed checks for the authenticated security event status and
flush commands, including refusal for ordinary accounts, aggregate output
and caller attribution. The host tests checked concurrent flushes and
sequence recovery after interruption between rotation and append.
[Security event collection qualification](../tools/security-events/README.md#qualification)

The desktop boot fixture exercised the installed collector through each
architecture's desktop init and verified that the early event reached a
private file. The accounts guest also moved the running executable and
observed collection across in-place restarts. A native run sampled peak
resident memory with a full ring.
[Desktop boot collection](../tools/security-events/README.md#desktop-boot-qualification)

On AArch64 and x86-64, authenticated status reported the collector running
through in-place restarts and stopped after termination. Both guests refused
a duplicate background process. Both desktop init fixtures reported the
boot-started collector running. [Collector lifecycle qualification](../tools/security-events/README.md#collector-status-qualification)

`vinix-admin services audit-status-json` reports the collector's liveness,
kernel sequence counts and current-boot log watermark. Both account guests
checked the read-only command through the authenticated action and tracked
the running state across an in-place restart and shutdown. Native tests
verified recovery of the previous log slot and handling of an old boot cursor.
[Collector JSON status qualification](../tools/security-events/README.md#collector-json-status-qualification)

`vinix-admin services audit-retention-json` reports the collector's configured
retention and verified active and archived log sizes through the audited
administrator action. The report contains aggregate metadata and leaves
audit records intact. Both packaged account guests checked authorization,
exact archive totals and unchanged log bytes.
[Audit retention report qualification](administration.md#audit-retention-report-qualification)

`vinix-admin services audit-flush-json` reports the saved watermark and the
counts of event rows and overwritten sequences recorded by that flush.
Both account guests compared the receipt with the private log and verified
administrator authorization and caller attribution. Native tests checked
duplicate flushes and rotation recovery.
[Audit flush receipt qualification](administration.md#audit-flush-receipt-qualification)

The process-inspection scenario for revision `c717b1d02` also passed on
both architectures. It checked help discovery, sampling the caller's own
process and denial for a foreign-owned process through `vinix-admin`.

| Architecture | Workspace | Inventory SHA-256 |
| --- | --- | --- |
| x86_64 | `section18-admin-inspect-amd64` | `6612e596b552207b0ca727bc67d3a443561991c323d5f0340180b5a16f792ae2` |
| AArch64 | `section18-admin-inspect-arm64-final` | `beafb0ac2da26fb989398941f5576b16a483fbc956d3a83c95a25a3dbc9a2a68` |

The managed OpenSSH listener and the organization certificate preflight
passed packaged OpenSSH guest tests on both architectures. The listener
test checked the installed administrator actions and audit records, an
ordinary account's denied stop, startup refusals, and the listener's port
closing after stop. The organization test checked certificate validation,
live login, account locking and revocation with disposable keys.
[Managed listener fixture](../tests/network/managed-ssh/README.md) · [Organization fixture](remote-organization.md#qualification)

The managed OpenSSH supervisor waits for an authenticated readiness
notification from the listener before reporting startup. The delayed-port
fixture reproduced false success on the earlier build. Both updated
guests refused the same occupied port and accepted working IPv4 and
IPv6 listeners.
[Managed SSH startup readiness qualification](../tests/network/managed-ssh/README.md#startup-readiness-qualification)

Both architectures used packaged OpenSSH to validate a listener reload.
Invalid settings left the old port serving, and valid settings moved the
listener to the new port under the same PID. An established authenticated
session carried traffic across the change. [Managed listener reload](../tests/network/managed-ssh/README.md#configuration-reload-qualification)

`vinix-admin services ssh-check` validates the OpenSSH configuration and host
keys through an audited administrator action. Both guest architectures
checked valid and invalid inputs, missing keys and ordinary account refusal.
An authenticated session and the managed listener stayed active during the
checks.
[Managed SSH configuration preflight](../tests/network/managed-ssh/README.md#configuration-preflight-qualification)

Explicit authorized SSH checks record `service_check_passed` or
`service_check_failed` in the system journal. Both packaged OpenSSH guests
verified three successes and three failures, a denied request, and
count-only export. Startup and reload retain their lifecycle records.
[SSH check journal qualification](../tests/network/managed-ssh/README.md#configuration-preflight-journal-qualification)

`vinix-admin services ssh-status-json` reports the managed listener state and
saved boot profile presence through the audited administrator action. Both
guest architectures checked each state through stop and reboot, exact JSON
over a pinned OpenSSH login, and refusal for an ordinary account or unsafe
profile.
[SSH status JSON qualification](../tests/network/managed-ssh/README.md#ssh-status-json-qualification)

At `d28746c95`, the standard account stager built and installed static
`vinix-admin`, `vinix-system` and `vinix-security-events` for AArch64 and
x86-64. Both roots contained the shipped reload action. Seven native test
files passed across command dispatch, authentication, journals and signed
updates. The complete staging roots, binary digests and logs are at
`~/.local/state/vinix/section18-admin-combined-d28746c95/combined-account-staging.tar.zst`.
The decoded archive matched the original paths, bytes, types, modes and
link targets. Its SHA-256 is `cc99eabfde7fedeed79cf8d71a90ea6f12ae196a8adb7620d091fe19a605b322`.

The workstation issuer signed initial and renewed certificates with a
disposable local SSH agent. Packaged OpenSSH on AArch64 and x86-64 accepted
both after Vinix preflight, allocated a terminal, and refused forwarding.
[Workstation issuance qualification](remote-organization.md#qualification)

`vinix-account ssh-renewal-status-json NAME HORIZON_SECONDS` checks a public
certificate against the enrolled authority and exact principal. It reports
the authenticated validity state and whether renewal is due within the
requested window, using the host clock. The packaged OpenSSH fixtures on
both QEMU architectures exercised the renewal reports and refused an
ordinary SSH account.
[Certificate renewal status qualification](remote-organization.md#certificate-renewal-status-qualification)

The workstation LDAP client queried a disposable OpenLDAP directory over TLS
and produced an enrollment review for an exact account. It refused wrong
trust and server names, ambiguous entries and wrong account case.
[Live LDAP qualification](remote-organization.md#live-ldap-fixture)

The live LDAP reconciliation fixture checked a match, drift and confirmed
absence, and refused to issue an actionable report on lookup failure or
ambiguity. Packaged OpenSSH guests on both architectures rejected stale and
replayed withdrawals. They refused the organization certificate after withdrawal
and accepted a fresh login with the account's separate authorized key.
[Reviewed LDAP withdrawal qualification](remote-organization.md#qualification)

A mixed batch passed over TLS against disposable OpenLDAP. Ambiguous and
failed lookups produced no batch output, and the offline selector refused a
truncated batch. Both packaged OpenSSH guests passed the shared review and
withdrawal regression. [LDAP batch review](remote-organization.md#review-a-batch-of-existing-enrollments)

Both packaged OpenSSH guests also passed the host batch capture, which
preserved nomination order and refused export through an ordinary account's
SSH session. The emitted snapshots drove a mixed live LDAP batch.
[Coherent host capture](remote-organization.md#review-a-batch-of-existing-enrollments)

Both OpenSSH guests also captured an inventory of up to 16 enrollments for
one pinned CA. An ordinary account was denied, and the administrator action
recorded the caller and outcome. The live TLS LDAP fixture reviewed the sorted
inventory and exercised ambiguity, trust failures and refusal to emit a
partial result.
[CA-scoped enrollment qualification](remote-organization.md#authority-inventory-qualification)

The managed listener also passed system journal checks on both architectures.
The fixture observed an unexpected listener exit and a forced stop, checked
PID and wait status as root, and verified ordinary-account refusal and the
aggregate export. [Managed listener journal qualification](../tests/network/managed-ssh/README.md#system-journal-qualification)

`vinix-admin network hosts-json` lists managed hostname mappings in JSON.
The set and removal review commands report the normalized entry and the
fingerprint used by the existing authorized apply actions. Both guest
architectures verified permissions and applied set and removal reviews
with JSON fingerprints.
[Managed hosts JSON qualification](managed-hosts.md#json-inventory-and-review-qualification)

Authorized managed hostname changes record success or failure in the private
system journal. Both guest architectures checked the four set and removal
outcomes, the count-only export, and ordinary-user access denial. Reviews,
denied requests, and direct invocations left no apply event.
[Managed hosts apply journal qualification](managed-hosts.md#managed-hosts-apply-journal-qualification)

Managed DNS passed on AArch64 and x86-64 with DHCP and a fixture DNS server.
Each guest preserved a preseeded static profile during DHCP publication,
rejected stale and unauthorized edits, checked libc resolution, and restored
the live DHCP source. A DNS-only pledged process could still read the normal
resolver path. The libc query used the existing `inet` and `dns` promises.
[Managed DNS verification](managed-dns.md#qualification)

`vinix-admin network dns-json` reports the active resolver. The static and
DHCP JSON review commands return ordered profiles and the fingerprint used
by the existing authorized apply commands. Both guest architectures
verified permissions and applied both profile types using JSON fingerprints.
[Managed DNS JSON qualification](managed-dns.md#json-status-and-review-qualification)

Authorized static and DHCP resolver applies record their outcomes in the
private system journal. The fixed events omit addresses and request data.
Both guest architectures checked all four outcomes, count-only export, and
the ordinary account's journal boundary. Read-only reviews and denied requests
left no apply event.
[DNS apply journal qualification](managed-dns.md#dns-apply-journal-qualification)

The installed-root DNS fixture passed three boots on each architecture.
It applied a static profile on a disposable journaled ext2 root, kept the
same static file across fresh DHCP publication, restored the DHCP profile,
and verified the live resolver inode and authorization audit after reboot.
The fixture booted its kernel from separate test media. [Installed-root DNS qualification](managed-dns.md#installed-root-reboots)

The static IPv4 fixture exercised the default DHCP path, a static address
and gateway, and refusal of a duplicate option on both architectures.
The guests read the live routes and exchanged TFTP packets with an
off-link address in static mode. IPv6 link-local addressing and an
independently configured static resolver survived each boot.
[Static IPv4 qualification](managed-ipv4.md#qualification)

On each guest architecture, the read-only interface inventory ran as UID
1000 and reported loopback and attached links with their identities, flags,
MTUs and addresses. The three scenarios covered loopback only, an attached
interface with IPv6 and an attached interface with a static IPv4 address.
[Network interface inventory qualification](network-interface-inventory.md#qemu-qualification)

The route inventory reported connected IPv4 routes and the configured
default gateway on Ethernet, and kept interfaces with no routes in the
response. Both architectures checked loopback, unconfigured Ethernet and
static IPv4 as UID 1000. Native parser tests also exercised compatible
IPv6 records.
[Route inventory qualification](network-interface-inventory.md#route-inventory-qualification)

`vinix-admin network status-json` reports cumulative receive and transmit
counters by interface. Both guest architectures checked loopback,
unconfigured Ethernet, and counter movement during a configured TFTP
exchange. An ordinary account also read the physical M1 counters with the
same AArch64 system binary used in QEMU.
[Traffic counter qualification](network-interface-inventory.md#traffic-counter-qualification)

`vinix-admin network traffic-delta-json` reports per-interface counter changes
over a measured interval. It checks link identities around both readings and
requires every reported counter to be comparable.
[Network traffic interval qualification](network-interface-inventory.md#network-traffic-interval-qualification)

`vinix-admin network interface-traffic-delta-json NAME SECONDS` samples one
named link and reports its receive and transmit counter changes. Native
tests checked that unrelated link changes can occur during sampling and
that a missing or replaced target causes an error. Both QEMU architectures
qualified loopback, unconfigured Ethernet and configured Ethernet.
[Named interface interval qualification](network-interface-inventory.md#named-interface-interval-qualification)

`vinix-admin network snapshot-json` joins the caller's link, address, route
and traffic views in one report. Both guest architectures checked three
link scenarios. The physical M1 returned the same topology as the
surrounding separate reads, with counters within the corresponding before
and after values over pinned SSH as UID 1000.
[Combined network snapshot qualification](network-interface-inventory.md#combined-network-snapshot-qualification)

`vinix-admin network interface-snapshot-json NAME` joins the link, addresses,
routes and counters for one named interface. It checks that the selected
interface remains the same and handles unrelated link changes. Both guests
verified loopback, unconfigured Ethernet, and static Ethernet as UID 1000.
[Selected interface snapshot qualification](network-interface-inventory.md#selected-interface-snapshot-qualification)

`vinix-admin network export-summary` reports counts for interfaces, link
state, addresses, and default routes in the caller's network namespace. The
JSON has no link names, addresses, gateways, or traffic counters. Both
architectures verified the counts through the installed command as UID 1000.
[Network summary export qualification](network-interface-inventory.md#network-summary-export-qualification)

`vinix-admin network export-tcp-listeners` reports IPv4 and IPv6 wildcard,
loopback, and specific bindings as counts. Both QEMU architectures checked
the installed command as UID 1000 with live listeners and an established
connection. The counts returned to baseline after closing the listeners.
[TCP listener export qualification](network-interface-inventory.md#tcp-listener-export-qualification)

`vinix-admin network tcp-listeners-json` adds a sorted view of the local
listener addresses, ports, and binding types. On both QEMU architectures,
an ordinary account checked the exact endpoints. The count-only export
retained its existing schema.
[Detailed TCP listener inventory qualification](network-interface-inventory.md#detailed-tcp-listener-inventory-qualification)

The reviewed live gateway checks changed and restored the route used by
off-link TFTP, verified DNS and link-local IPv6 preservation, and rejected
stale snapshots and unauthorized requests. Restoring a gateway required a
new review of the active state. [Live gateway qualification](managed-ipv4.md#live-gateway-qualification)

Both guest architectures applied an authenticated live IPv4 profile to a
different subnet, completed a transfer from the new address, and restored
the previous configuration and connectivity. The checks verified the
rtnetlink address and routes, rejected stale and unauthorized changes, and
preserved IPv6 and DNS. [Live static profile qualification](managed-ipv4.md#live-static-profile-qualification)

`vinix-admin network ipv4-profile-json` and `ipv4-profile-review-json`
report the live static profile and a proposed change in versioned JSON.
Both guest architectures matched the text review fingerprint, applied a
change using that fingerprint, and restored the original profile using a
fresh JSON review.
[Live IPv4 JSON qualification](managed-ipv4.md#live-ipv4-json-qualification)

The reviewed IPv4 trial starts an on-machine watchdog. Both guest
architectures restored the prior profile on timeout, accepted a fresh
authenticated confirmation, and preserved a newer profile when an
outstanding trial was superseded. The authorization audit identified
the initiating and confirming administrator.
[IPv4 trial and recovery qualification](managed-ipv4.md#live-static-ipv4-trial-qualification)

`vinix-admin network ipv4-profile-cancel FINGERPRINT` restores the prior
profile before the trial deadline through an audited administrator action.
The watchdog acknowledges cancellation after the revision-checked restore.
It preserves a superseding change and finishes an accepted restore if the
requester disconnects. Both guest architectures recovered UDP connectivity
on the restored address and checked fingerprint and authorization refusal.
[IPv4 trial cancellation qualification](managed-ipv4.md#ipv4-trial-cancellation-qualification)

On both architectures, a host OpenSSH client confirmed a trial over a
fresh pinned connection at the candidate address. In a separate
unconfirmed trial, it reconnected to the prior address after expiry.
The guests checked the destination address, ordinary login UID and audit
attribution. Both guests and the client ran on the same physical host.
[OpenSSH reconnect qualification](../tests/network/ipv4-trial-ssh/README.md#qualification)

`vinix-admin network ipv4-profile-trial-status` reports an active trial's
remaining seconds and fingerprint through the administrator action. Both
guests recovered the fingerprint across a pinned OpenSSH reconnect and
used it to confirm the trial. The authorization and cancellation checks also
verified inactive and superseded states.
[IPv4 trial status qualification](managed-ipv4.md#ipv4-trial-status-qualification)

The versioned `ipv4-profile-trial-status-json` command reports the same
trial state over the audited administrator action. Both architectures
used a fingerprint recovered from JSON over a pinned SSH reconnect to
confirm a trial. The local fixtures also checked supersession and refusal
by the CLI, system tool and authorization daemon.
[IPv4 trial JSON status qualification](managed-ipv4.md#ipv4-trial-json-status-qualification)

Completed live IPv4 trials have separate fixed journal events for
confirmation, cancellation, successful expiry restoration, supersession
and restore failure. Both account guest architectures checked the first
four outcomes alongside the supervisor's existing wait statuses. Pinned
OpenSSH sessions on both architectures also verified confirmation and
expiry after reconnecting. The native test checked the restore-failure mapping.
[IPv4 trial journal outcome qualification](managed-ipv4.md#ipv4-trial-journal-outcome-qualification)

Authorized immediate IPv4 gateway and profile applies record fixed success
or failure outcomes in the private system journal. Both guest architectures
checked the count-only export and verified that trials retain their own
separate outcomes.
[Immediate IPv4 apply journal qualification](managed-ipv4.md#immediate-ipv4-apply-journal-qualification)

Reviewed logical volume creation passed on AArch64 and x86-64. The fixture
issued read-only and writable mapping requests through the installed admin
command, denied an ordinary account, refused a changed review and occupied
slots, checked the audit results, and compared the backing disk bytes.
[Reviewed mapping fixture](../tests/storage-volumes/managed-map/README.md)

Reviewed growth and removal also passed on both architectures. Each guest
checked administrator authorization, successful and failed audit outcomes,
refusal of altered boot identity and stale mapping state even after slot reuse,
and unchanged backing disk bytes. The full storage host runner passed its
three test files with AddressSanitizer and UndefinedBehaviorSanitizer.
[Reviewed volume verification](../tests/storage-volumes/managed-map/README.md#reviewed-growth-and-removal)

The JSON mapping reviews expose the same checked proposals and fingerprints
for creation, growth and removal. Both guest architectures verified the
existing apply commands, the caller's device permissions and unchanged
backing disk bytes.
[Mapping review JSON qualification](../tests/storage-volumes/managed-map/README.md#mapping-review-json-qualification)

Authorized volume mapping creation, growth and removal record fixed success
or failure outcomes in the private system journal. Both guest architectures
verified the count-only export and ordinary-account access denial, and
confirmed that the backing disk remained byte identical.
[Storage mapping journal qualification](../tests/storage-volumes/managed-map/README.md#storage-mapping-journal-qualification)

`vinix-admin storage status-json DEVICE` exposes the block status snapshot as
versioned JSON under the caller's device permissions. AArch64 and x86-64 guests
checked mapper geometry and generation across growth, readable raw devices and
denial on a restricted path. On the physical M1 both ANS targets denied the
ordinary account and produced no JSON.
[Block status JSON qualification](../tests/storage-volumes/managed-map/README.md#block-status-json-qualification)

`vinix-admin storage health-json DEVICE` summarizes validated ATA, NVMe and
ANS health under the caller's device permissions. Its output omits device
identifiers and raw firmware payloads. The x86-64 guest checked healthy ATA and
an NVMe warning. AArch64 checked unsupported VirtIO, and both checked denial
through a restricted path.
[Device health JSON qualification](../tests/storage-health/README.md#device-health-json-qualification)

`vinix-admin storage mounts-json` reports the caller's mount namespace,
including mount and parent IDs, device numbers, and read-only state. AArch64
and x86-64 QEMU guests checked an ordinary user's copied namespace, escaped
paths and a read-only bind. On the physical M1 the direct command matched all
eight kernel mount records as UID 1000 over pinned SSH.
[Mount inventory qualification](administration.md#mount-inventory-qualification)

`vinix-admin storage capacity-json PATH` reports filesystem capacity and
the read-only flag for a path under the caller's credentials. Both QEMU
architectures distinguished a writable mount from its read-only bind and
refused an ordinary account's lookup through a restricted directory.
[Filesystem capacity qualification](administration.md#filesystem-capacity-qualification)

`vinix-admin storage capacity-interval-json` reports two capacity readings
under the caller's credentials. It holds the first descriptor and compares
the mount and device identities when it resolves the path again.
[Filesystem capacity interval qualification](administration.md#filesystem-capacity-interval-qualification)

`vinix-admin storage mounts-capacity-json` ties each capacity reading to the
mount ID and device numbers on its open descriptor. Both QEMU architectures
checked escaped paths, a read-only bind, zero procfs totals, and missing
capacity for covered and inaccessible mounts in an ordinary caller's namespace.
The physical M1 matched all eight live mounts as UID 1000 over pinned SSH.
[Mount capacity inventory qualification](administration.md#mount-capacity-inventory-qualification)

The x86-64 UEFI alternate-slot fixture installed an original ext2 system,
refused an occupied alternate and interrupted a separate install after a
partial EFI write. It booted the original from disk, retried the alternate,
booted the candidate through its own EFI partition, and rolled back to the
original persistent marker. The candidate writes preserved the original EFI
partition and root, both GPT copies and a neighboring data partition.
[Alternate-slot qualification](../tests/iso-alternate-install/README.md#qualification)

An x86-64 QEMU guest booted the original installed slot, the signed candidate,
and the restored original. The last two boots used the same staged OVMF
variable image. Fresh boot receipts matched both slot identities, persistent
files survived, and firmware consumed `BootNext` while preserving
`BootOrder`. [One-shot installed-slot qualification](../tests/iso-alternate-install/README.md#one-shot-installed-slot-qualification)

The signed x86-64 fixture also verified a healthy candidate before its
deadline. With the candidate probe withheld, a private QMP reset returned
to the original slot using the same QEMU process, writable firmware image
and disk overlay. A fresh receipt matched the original signed image and
the persistent marker survived. [Supervised rollback qualification](../tests/iso-alternate-install/README.md#supervised-rollback-qualification)

The signed x86-64 replay installed both approved ISOs directly from the
staged caches. An ordinary account captured disk-only receipts for the
original and candidate.
The workstation verified both EFI UUIDs and signed file digests, and rejected
stale challenges, a stale source marker and the wrong slot. The fixture also
matched both installed EFI kernels to their signed images and checked byte
preservation through the interruption and rollback.
[Installed slot verification](system-update-review.md#verify-an-installed-uefi-slot)

The root-only installed-readiness command adds the current boot UUID to
the installed measurement and requires a first-frame event from that boot.
The x86-64 fixture ran the normal boot helper through a controlled
console graphics transition on the candidate and restored original.
It rejected an earlier journal record, an ordinary caller and a repeated
boot UUID. [Installed readiness qualification](../tests/iso-alternate-install/README.md#desktop-first-frame-receipt-qualification)

The signed x86-64 supervisor can now require first-frame evidence in
addition to the installed receipt. A healthy candidate passed both checks.
With its first-frame message withheld, the supervisor verified the
candidate's installed files, reset the guest at its deadline, and verified
the restored original's fresh first-frame receipt.
[Supervised first-frame qualification](../tests/iso-alternate-install/README.md#supervised-first-frame-qualification)

`vinix-admin diagnostics desktop-health` exposes recent compositor event-loop
progress to the owner of the running desktop session. The headless compositor
checked a real event-loop poll. Both guest architectures verified the broker's
startup, polling deadline, recovery and shutdown through the session helper.
[Desktop health qualification](../tests/session-services/README.md#desktop-health-qualification)

The desktop owner can now produce a challenge-bound receipt for the
current boot. The workstation verifies a responsive sample against the
expected challenge, signed installed measurement, EFI partition and
first-frame boot UUID.
[Verify live health on the installed slot](system-update-review.md#verify-live-health-on-the-installed-slot),
[boot-bound receipt qualification](../tests/session-services/README.md#boot-bound-desktop-health-receipt-qualification)

The workstation observer verifies the signed candidate and first-frame
receipt before opening SSH. The pinned OpenSSH fixture checked three fresh
responsive samples on one boot and rejected a replay, a different boot
UUID, a forced stall, a timeout and a wrong host key.
[Pinned SSH health qualification](../tests/installed-health-ssh/README.md#qualification)

`vinix-system-update observe-installed-health-ssh` can collect first-frame
readiness and three health samples in one read-only observation of an
installed slot. The loopback OpenSSH run used retained signed x86-64 inputs
and checked readiness retries, expiry, host pinning and boot changes.
[SSH-only readiness qualification](../tests/installed-health-ssh/README.md#ssh-only-readiness-and-health-qualification)

`vinix-system-update check-installed-ready-ssh` verifies the first-frame
receipt from a pinned SSH host. The loopback OpenSSH fixture replayed signed
installation evidence, retried a pending first frame, and matched the local
verifier's JSON byte for byte with zero desktop health requests.
[SSH first-frame qualification](../tests/installed-health-ssh/README.md#readiness-only-ssh-qualification)

`vinix-system-update check-installed-ssh` verifies the signed installed slot
with one disk receipt request over pinned SSH. The loopback OpenSSH replay
matched the local verifier against retained signed x86-64 measurements,
with zero desktop readiness or health requests.
[Disk-only installed-slot SSH qualification](../tests/installed-health-ssh/README.md#disk-only-installed-slot-ssh-qualification)

Installed-slot verification can require the GPT disk and root partition
UUIDs alongside the EFI partition UUID. The pinned OpenSSH replay checked
the identifiers against signed x86-64 installation evidence and refused a
mismatch before health sampling, firmware staging or changing the selector.
[Installed GPT UUID qualification](../tests/installed-health-ssh/README.md#installed-gpt-uuid-qualification)

Managed x86-64 VM trials can carry the GPT disk and root partition UUIDs
in the private ticket. Both confirmation paths refuse a different root
before requesting desktop health. The signed QEMU fixture verified
automatic and manual confirmation with all three GPT identifiers, then
checked restoration of the original slot in separate unconfirmed trials.
[Managed GPT slot pin qualification](../tests/iso-alternate-install/README.md#managed-gpt-slot-pin-qualification)

Both QEMU architectures also exercised packaged PAM OpenSSH with two
ordinary UIDs. The production admin and session helpers returned fresh
challenge-bound receipts across startup, stall, recovery and shutdown,
and isolated each user's broker. The boot media for this transport test
was an initramfs, with signed ext2 readiness checked separately.
[Pinned SSH health receipts from Vinix guests](../tests/installed-health-ssh/vinix-guest/README.md#qualification)

The signed x86-64 alternate-slot fixture also exercised OpenSSH from the
installed ext2 candidate itself. The workstation verified its first-frame
receipt over owned serial, then collected three responsive samples from the
same boot through pinned SSH. It selected the reviewed VARS template and
prepared a matching working copy, then rejected a deliberate broker stall
on the running candidate. The firmware boot order and original backing
bytes passed the preservation checks.
[Signed installed SSH qualification](../tests/iso-alternate-install/README.md#signed-installed-ssh-qualification)

The health-gated promotion command rechecks the firmware approval after
sampling. A loopback OpenSSH fixture exercised the stall and changed
firmware checks. The healthy path emitted the same firmware bytes as the
standalone offline tool, and two x86-64 cold boots selected the signed
candidate and returned fresh first-frame receipts.
[Health-gated promotion qualification](../tests/installed-health-ssh/README.md#health-gated-promotion-qualification)

The template selector checks the current and incoming SHA-256 values and
retains both images in a private directory. The x86-64 fixture used a
prepared copy for two candidate boots, switched the selector back and
verified the original slot's first-frame receipt using a second copy.
[Template selection and recovery qualification](../tests/installed-health-ssh/README.md#template-selection-and-recovery-qualification)

The combined health and selection command checks the selected template
and firmware review before contacting SSH and reopens the bank after the
observation. The loopback fixture rejected a stall, preserved a competing
selection made during sampling and prepared a candidate copy that passed
two signed x86-64 cold boots.
[Combined health and template qualification](../tests/installed-health-ssh/README.md#combined-health-and-template-qualification)

The x86-64 managed VM can activate the reviewed template after a confirmed
guest shutdown. Its signed ext2 fixture checked a rejected digest while the
original guest stayed online, restarted into the candidate, and cold-booted
the restored original template. All three boots returned fresh readiness
receipts, and a failed QEMU launch restored the previous working firmware.
[Managed template activation qualification](../tests/iso-alternate-install/README.md#managed-template-activation-qualification)

The signed managed x86-64 trial ran the candidate with `BootNext` in a private
firmware copy. An unconfirmed boot expired after 15 seconds and returned to
the original slot after a graceful shutdown. Three pinned OpenSSH samples
confirmed a second candidate, which remained online past its 42-second
deadline. Both paths preserved the normal working firmware during the trial.
[Managed slot trial and rollback qualification](../tests/iso-alternate-install/README.md#managed-slot-trial-and-rollback-qualification)

The managed x86-64 trial can collect first-frame readiness and desktop health
through the same pinned SSH endpoint. The desktop account can read
the current boot's root-published first-frame evidence without access to the
private boot journal. The signed ext2 fixture exercises pending readiness,
host key refusal, three health samples from the verified boot, and rollback
after an unconfirmed deadline.
[Automatic SSH readiness qualification](../tests/iso-alternate-install/README.md#automatic-ssh-readiness-qualification)

The signed x86-64 slot fixture verified three live health samples across
six seconds after the candidate's first frame. A second run paused the
fixture's compositor polling after the first responsive sample. The broker
reported a stall, QMP acknowledged one reset, and the original slot returned
three responsive samples with a fresh boot UUID. Production guest supervision
remains open.
[Supervised live desktop qualification](../tests/iso-alternate-install/README.md#supervised-live-desktop-qualification)

The signed promotion fixture used that live health check before reviewing a
new persistent `BootOrder`. Two cold x86-64 boots selected the promoted
candidate. A reviewed reversal and the retained original firmware copy each
booted the original slot with a fresh verified receipt. The stalled candidate
run restored the original without staging promotion.
[OVMF slot promotion qualification](../tests/iso-alternate-install/README.md#ovmf-slot-promotion-qualification)

A native admin build at `b23c79eac` listed the IPv4 trial, confirmation and
installed-readiness commands together. All four dispatch, network profile
and installed receipt test files passed. The verified binary, help output
and test logs are in
`~/.local/state/vinix/section18-service-restarts/admin-integration.tar.zst`.
Its SHA-256 is
`1edb0ec48f0cd86eaf652de61146a6dab5004c0ed065883290029d38c312a638`.

The fleet fixture exercised pinned SSH options, a real host PTY, exact review
matching and read-only recovery audit after a simulated ambiguous apply. It
used local SSH stand-ins for target operations. [Fleet verification](fleet-deployment.md)

The packaged fleet fixture passed on AArch64 and x86-64. Each run staged
the lock through SFTP and applied signed packages through SSH and an
administrator PTY on two disposable targets.
It checked independent audit results and refusal of a wrong host key,
administrator password and modified lock. Each guest verified the payloads,
baseline package and audit attribution. [Packaged fleet verification](fleet-deployment.md#packaged-openssh-in-qemu)

Fleet audit receipts verify every locked package and dependency on each
selected pinned host. Two-host AArch64 and x86-64 QEMU runs checked missing,
mixed and complete coverage and refused publication when the second host's
lock bytes changed. Saved coverage can be inspected offline.
[Saved fleet coverage verification](fleet-deployment.md#saved-fleet-coverage-verification)

`vinix-fleet audit-save-all` selects every host in the approved review and
checks all inventory pins before SSH. It saves a private report covering
every locked package and dependency on each reviewed host. It only publishes
after every reviewed host returns a complete audit. Two packaged OpenSSH
guests on each architecture verified drift and complete coverage, and a
changed lock on the second target prevented publication. Both full guest
archives restored from durable storage to their original typed inventories.
[Full reviewed coverage qualification](fleet-deployment.md#full-reviewed-coverage-qualification)

`vinix-fleet verify-audit` checks a saved audit offline against the approved
review, deployment lock, and complete set of pinned hosts. The retained
OpenSSH captures from both architectures verified full coverage with and
without drift. The same replays rejected a single-host audit from a two-host
review.
[Offline full audit verification](fleet-deployment.md#offline-full-audit-verification-qualification)

`vinix-fleet export-audit` uses the same offline verification and emits
aggregate host, package-row and drift-field counts. The retained OpenSSH
captures from both architectures returned exact counts before, during and
after rollout. A partial audit or a different approved review produced no JSON.
[Offline count-only audit export qualification](fleet-deployment.md#offline-count-only-audit-export-qualification)

`vinix-fleet audit-all` reports `match`, `drift` or `unavailable` in JSON for
every reviewed host in alias order. The command checks complete dependency
coverage. Both packaged OpenSSH guest pairs returned the other host's
verified status when the second host's lock changed.
[Full fleet JSON audit qualification](fleet-deployment.md#full-fleet-json-audit-qualification)

`vinix-fleet review-all` saves one review for every pinned host in inventory
alias order, up to the existing eight-host receipt limit. Both packaged
OpenSSH guest pairs matched the explicitly ordered review terms and refused
publication when the second host's lock changed.
[Full inventory review qualification](fleet-deployment.md#full-inventory-review-qualification)

`vinix-fleet check-review` checks the approved proposal and current disk
budget for every reviewed host through pinned SSH. Operators can detect a
changed proposal or an unavailable host before starting a rollout.
[Live approval preflight qualification](fleet-deployment.md#live-approval-preflight-qualification)

`vinix-fleet apply-all INVENTORY RECEIPT_DIR SHA256 --preflight LOCK` requires
all reviewed hosts to pass pinned, read-only checks before the first apply.
Both OpenSSH guest pairs verified that a changed lock on the second host
prevented changes to either host. A fresh review still required each host's
administrator approval.
[Checked rollout qualification](fleet-deployment.md#checked-rollout-qualification)

`vinix-fleet apply-all --save-result` saves private JSON Lines checkpoints
bound to the approved receipt. The last complete line identifies a blocked
preflight or records the state of a partial rollout. Both packaged OpenSSH
guest pairs checked refusal, partial rollout and a confirmed retry. A
native interruption test preserved a confirmed first host and an
unconfirmed second host.
[Saved rollout result qualification](fleet-deployment.md#saved-rollout-result-qualification)

`vinix-fleet inspect-result` verifies a checkpoint file against its approved
review and validates each complete transition. All 14 retained native and
packaged OpenSSH guest results replayed offline and matched their latest
complete checkpoint. Invalid histories returned no report.
[Offline rollout result inspection qualification](fleet-deployment.md#offline-rollout-result-inspection-qualification)

`vinix-fleet compare-results` compares the latest complete checkpoint from
each of two saved rollout journals under one approved fleet receipt. It
reports each attempt's preflight and outcome and the host statuses that
changed. Retained AArch64 and x86-64 rollout journals passed the offline
replay and refusal checks.
[Offline rollout comparison qualification](fleet-deployment.md#offline-rollout-comparison-qualification)

`vinix-fleet export-result-changes` reports the two attempt outcomes and
counts of host status transitions from the same approved review. The
offline check used saved packaged OpenSSH journals from both guest
architectures and verified each direction with the exact count-only schema.
[Count-only rollout transition qualification](fleet-deployment.md#count-only-rollout-transition-qualification)

`vinix-fleet export-result` validates the same saved history and reports
confirmed, unconfirmed and skipped host counts. The offline replay checked
all 14 retained results and the complete, failed and unfinished outcomes.
[Count-only rollout result qualification](fleet-deployment.md#count-only-rollout-result-qualification)

`vinix-fleet audit-result` validates a saved checkpoint and uses the approved
package lock to audit its unconfirmed host over pinned SSH. A checkpoint with
no unconfirmed host returns locally. The packaged OpenSSH guests checked
drift and match after partial rollout and refusal when the remote lock changed.
[Checkpoint recovery audit qualification](fleet-deployment.md#checkpoint-recovery-audit-qualification)

`vinix-fleet export-result-audit` runs the same checkpoint recovery audit
and reports the audit status and counts of matching, missing and changed
package rows.
[Checkpoint recovery audit export qualification](fleet-deployment.md#checkpoint-recovery-audit-export-qualification)

`vinix-fleet export-audit-all` checks the full approved package set on every
pinned host in a review. It reports aggregate counts of matching, drifting
and unavailable hosts.
[Live audit count export qualification](fleet-deployment.md#live-audit-count-export-qualification)

`vinix-fleet review-remaining` uses the last complete rollout checkpoint to
request fresh proposals for skipped and unconfirmed hosts. It checks the
approved lock and selected host pins before connecting and publishes one new
receipt after all selected proposals cover the locked package set.
[Remaining host review qualification](fleet-deployment.md#remaining-host-review-qualification)

`vinix-fleet verify-recovery-review` checks a fresh recovery review offline
against the original review, the saved rollout, and the approved package
lock. The replay verified the exact unfinished hosts and their SSH pins
from retained AArch64 and x86-64 OpenSSH rollout records.
[Offline recovery review qualification](fleet-deployment.md#offline-recovery-review-qualification)

`vinix-fleet export-recovery-review` verifies both approvals offline and
reports the saved rollout outcome, host counts, and the locked package count
per remaining host. Replays of retained AArch64 and x86-64 OpenSSH receipts
verified the count-only output and generic refusal diagnostics.
[Offline recovery review export qualification](fleet-deployment.md#offline-recovery-review-export-qualification)

`vinix-fleet export-review-check` counts ready, changed, insufficient-space,
and unavailable hosts from the approved live preflight. Both packaged
OpenSSH guest pairs verified the counts and exit statuses for readiness,
one unavailable host, and a changed proposal. The result omits host
identities, proposal details, and disk byte counts.
[Count-only live preflight qualification](fleet-deployment.md#count-only-live-preflight-qualification)

`vinix-fleet compare-audit` verifies both audit digests and the common
deployment lock before comparing package coverage on the same pinned hosts.
The offline replays of both architecture captures report introduced,
resolved and changed drift.
[Offline audit comparison verification](fleet-deployment.md#offline-audit-comparison-verification)

`vinix-fleet export-audit-changes` verifies both audits against the complete
approved review and deployment lock, then reports counts of introduced,
resolved and changed package drift. Retained OpenSSH captures from both
architectures checked the counts and the refusal of partial coverage.
[Offline count-only audit comparison qualification](fleet-deployment.md#offline-count-only-audit-comparison-qualification)

`vinix-fleet compare-reviews` verifies two saved proposals against the same
deployment lock and pinned hosts, then compares package actions, versions
and permission declarations offline. The retained AArch64 and x86-64
rollout proposals showed which host's reviewed actions changed after a
partial apply.
[Offline proposal comparison verification](fleet-deployment.md#offline-proposal-comparison-verification)

`vinix-fleet export-review-changes` verifies the two approved proposals and
reports counts of hosts and added, omitted or changed package rows. Retained
OpenSSH proposals from both guest architectures produced the expected counts
offline. Invalid pins, mismatched scope and incomplete package closure were
refused before a report was emitted.
[Offline count-only proposal comparison qualification](fleet-deployment.md#offline-count-only-proposal-comparison-qualification)

`vinix-fleet apply-all` checks the complete approved inventory before
contacting hosts, then applies the exact review in host alias order.
Both packaged OpenSSH guest pairs verified stop-on-failure reporting and
recovery with a new review after a partial rollout.
[Ordered rollout verification](fleet-deployment.md#ordered-rollout-verification)

Each guest architecture also exercised directory review across two pinned
packaged OpenSSH guests and a TLS-verified OpenLDAP endpoint. The hosts
audited their inventories under their respective administrator identities
and kept both test enrollments. [Fleet directory qualification](remote-organization.md#fleet-directory-qualification)

An offline comparison of two approved fleet reviews reports added, removed
and changed enrollments across the same pinned hosts and directory scope.
The workstation checks covered principal and status changes, reenrollment,
digest and scope refusals, and the existing single-account selection flow.
[Fleet directory comparison](fleet-directory-comparison.md#verification)

`vinix-ssh-directory --export-fleet-changes` verifies the same pinned
receipts and reports counts of added, removed and changed enrollments.
Offline replays from both guest architectures checked exact counts and
refused mismatched host or authority scope before emitting a report.
[Count-only directory export qualification](fleet-directory-comparison.md#count-only-export-qualification)

`vinix-ssh-directory --export-fleet-status` verifies one approved review and
reports selected hosts, empty inventories, and counts of matching, drifting,
or absent directory enrollments. Offline replays of the retained OpenSSH and
TLS LDAP reviews from both guest architectures verified the same counts and
refused partial host selections and altered receipts.
[Count-only fleet status qualification](fleet-directory-comparison.md#count-only-fleet-status-qualification)

`vinix-ssh-directory --list-fleet-absences` lists the host and account pairs
with reviewed LDAP absences in an approved fleet receipt. It validates the
entire pinned scope offline. Both retained OpenSSH and TLS LDAP captures
passed the replay and preserved the separate withdrawal selector results.
[Fleet absence list qualification](fleet-directory-comparison.md#fleet-absence-list-qualification)

`vinix-ssh-directory --list-fleet-repeated-absences` identifies unchanged
enrollments marked absent in both approved snapshots under the same pinned
host, SSH authority, and LDAP scope. Retained OpenSSH and TLS LDAP receipts
from both guest architectures passed the offline replay.
[Repeated fleet absence qualification](fleet-directory-comparison.md#repeated-fleet-absence-qualification)

`vinix-ssh-directory --select-fleet-repeated-review` prepares one withdrawal
review from an unchanged enrollment that was absent in two approved fleet
receipts. It verifies the current host pin, and applying the withdrawal still
requires separate authorization on that host. Offline replays passed
using retained receipts from both architectures. The live loopback TLS
LDAP regression also passed.
[Repeated fleet withdrawal qualification](fleet-directory-comparison.md#repeated-fleet-withdrawal-qualification)

`vinix-ssh-directory --list-fleet-drift` lists the reviewed host and account
with its enrolled principal and the principal returned by LDAP. It verifies
the approved receipt and every selected host pin offline.
[Fleet drift list qualification](fleet-directory-comparison.md#fleet-drift-list-qualification)

`vinix-ssh-directory --list-fleet-repeated-drift` reports a principal
mismatch that agrees across two approved reviews of the same pinned scope.
Retained captures from both architectures checked exact principal casing
and scope validation. A separate live loopback TLS LDAP regression passed.
[Repeated fleet drift qualification](fleet-directory-comparison.md#repeated-fleet-drift-qualification)

`vinix-ssh-directory --select-fleet-repeated-drift` selects one account and
host whose enrollment and replacement principal agree in two approved
receipts. On that host, `vinix-account ssh-update-principal-reviewed` applies
the review under the account lock and preserves the installed authority.
Retained receipts from both architectures verified selection. Packaged
OpenSSH guests on both architectures rejected stale reviews and accepted the
replacement certificate after the update.
[Fleet selection qualification](fleet-directory-comparison.md#repeated-fleet-principal-change-selection-qualification) · [Host update qualification](remote-organization.md#reviewed-principal-update-qualification)

`vinix-ssh-directory --export-fleet-repeated-status` reports totals for
comparable hosts, repeated absences and repeated principal drift. It checks
both approved receipts and omits host and account identities from the output.
Retained OpenSSH and TLS LDAP captures from both architectures passed.
[Repeated directory count qualification](fleet-directory-comparison.md#repeated-directory-count-export-qualification)

## Release verification

`vinix-system-update compare-images` authenticates two approved cached releases
and reports changes to their signed boot archive inventories. The retained
x86-64 fixture identified the two changed release markers, reversed their
before and after values, and refused modified assets and a mismatched approval.
[Boot archive comparison qualification](system-update-review.md#boot-archive-comparison-qualification)

`vinix-system-update export-image-changes` verifies both signed images and
review pins before returning only the numbers of added, removed and changed
archive members. A retained signed x86-64 replay verified exact counts and
empty standard output for modified inputs or a mismatched approval.
[Boot archive count export qualification](system-update-review.md#boot-archive-count-export-qualification)

`vinix-system-update compare-packages` compares the signed package receipts
from two approved release caches offline. Replays for both architectures
matched the retained application IDs, publisher pins, configuration digests,
and deployment digests in both directions.
[Signed package comparison qualification](system-update-review.md#signed-package-comparison-qualification)

`vinix-system-update export-package-changes` rechecks both signed package
selections and returns application and publisher counts with flags for
configuration and deployment changes. Retained signed releases for both
architectures verified the output and refusal of a wrong approval or edited
receipt.
[Signed package change export qualification](system-update-review.md#signed-package-change-export-qualification)

`vinix-admin updates status-json` reports the installed and cached release
tags, their channels and their comparison under the caller's read
permissions. Both guests checked exact output, same-day numbering,
channel separation and unavailable input. Signed update review uses the
same parser.
[Release status qualification](release-management.md#release-status-qualification)

The desktop preserves the boot cache after showing its update notice. In
both guests an ordinary account claimed the notice once per boot, another
account had its own claim, and release status returned the same cached tag
afterward.
[Retained release cache qualification](release-management.md#retained-boot-release-cache-qualification)

Both ISO builders produced matching SHA-256 digests from two assemblies
with identical kernel, initramfs and pinned Limine bytes. The fixture varied
the input paths, file timestamps, time zone and clock, and checked the boot
catalogs. It used synthetic kernel and initramfs inputs.
[Fixed-input assembly verification](reproducible-iso-assembly.md)

Two cold AMD64 assemblies using the pinned November 28 desktop release
components produced byte-identical 119,322,624-byte ISOs. Separate BIOS and
UEFI guests unpacked 3,251 entries and reached desktop startup.
[Production component replay](reproducible-iso-assembly.md#replay-a-desktop-release-on-amd64)

Two cold AArch64 assemblies from verified November 28 release inputs produced
identical 131,260,416-byte ISOs. Both read-only UEFI guests unpacked 3,052
entries, ran the release's init and loaded the native desktop executable.
[AArch64 production component replay](reproducible-iso-assembly.md#replay-a-desktop-release-on-aarch64)

New AArch64 and AMD64 media include the pinned Limine license and third-party
notices. The image manifest binds the bootloader's firmware files, source
identity and the notices on the finished ISO. Two fixed-input assembly
runs on each architecture matched byte for byte. The verifier rejected a
replaced license and still verified the retained earlier manifests.
[Limine provenance qualification](release-management.md#limine-provenance-qualification)

The Limine provenance helper uses `TMPDIR` for private archive extraction.
Both ISO scripts assembled retained kernel and initramfs inputs with scratch
paths containing spaces. The x86-64 diagnostics guest also booted with the
stock helper using the configured scratch directory.
[Limine scratch qualification](release-management.md#limine-scratch-qualification)

Small ISO fixtures verified the original rebuilt musl loader, copyright
notice and loader alias after production staging. They rejected changes to
each file or link. The checks covered musl 1.2.5 on both architectures and
1.2.6 on AArch64. Retained image manifests without the receipt still verified.
[Rebuilt musl loader qualification](release-management.md#rebuilt-musl-loader-qualification)

Independent kernel-only runs of the production scripts matched byte for byte
on AArch64 and x86-64 at a fixed source date. The runs used cold checkouts with
different paths, source timestamps, time zones and build parallelism. The
kernel ELFs retain debug information. [Independent kernel build verification](reproducible-kernel-builds.md#verify-two-independent-builds)

Two cold production builds per architecture produced matching compositor and
service ELFs, diagnostic boot symlinks and normalized overlay archives. The
checks used separate source, sysroot, build and cache paths and pinned the V
runtime bytes and its path for each pair. [Native desktop build qualification](reproducible-native-desktop.md)

Image manifest checks on both architectures matched the actual compositor,
four services and diagnostics boot link from the retained native desktop
proofs. Test ISOs with a changed link failed both record and verify. The
native checks also covered changed binaries, modes and receipt framing.
[Native desktop image provenance](reproducible-native-desktop.md#bind-a-qualification-to-a-release-image)

Two independent offline production runs built the same 270,182,400-byte
AArch64 compact desktop devtools archive from 29 pinned Alpine APKs. The
check verified the packaged GCC, Vim and btop ELF architectures, the embedded
package receipt, and the GCC hard link through desktop extraction.
[Independent devtools build verification](reproducible-devtools-layer.md#verify-independent-production-builds)

Two independent offline AMD64 builds produced the same 305,295,360-byte
Alpine base archive from the desktop staging step. The cases checked ELF
targets, link identities, modes, pinned provenance and preservation of the
previous archive after an invalid epoch. [AMD64 Alpine userland verification](reproducible-amd64-alpine-layer.md#qualification-result)

Both pinned Alpine minirootfs archives passed receipt and ISO manifest
fixtures. The verifier reported regular files that still matched their
archive path and bytes. An older compact AArch64 image verified against its
original inventory. [Base minirootfs verification](alpine-userland-provenance.md#base-minirootfs)

The base userland builders record the pinned Oh My Zsh source archive and
original license. An image with the receipt must match the staged startup
script and both copies of the license. The desktop assembly keeps the
receipt and public notice with the optional shell component. Both base
userland builds and both unbooted ISO fixtures passed.
[Oh My Zsh source qualification](alpine-userland-provenance.md#oh-my-zsh-source-qualification)

Both X11 overlay builds staged separate receipts for their Alpine 3.21 and
legacy GLX Alpine 3.20 inputs. The ISO fixtures checked original regular
paths and bytes, including attribution of the older `libGL` payload where
it replaced the newer one. [X11 and legacy GLX](alpine-userland-provenance.md#x11-and-legacy-glx)

The X11 builders authenticate the Alpine 3.21 community index and all 15
selected APKs on AArch64 and x86-64 before extracting their payloads.
Both production layers reproduced the original receipts, and unbooted ISO
fixtures verified the package provenance from the resulting stages.
The remaining Alpine 3.21 main packages still use their recorded archive
digests. Their historical signed identities are only partially available.
[X11 community APK authentication qualification](alpine-userland-provenance.md#x11-community-apk-authentication-qualification)

The X11 builders authenticate the signed Alpine 3.20 index and all four
legacy GLX packages before extraction on AArch64 and x86-64. Both legacy
receipts and package lists matched the prior stages.
[Legacy GLX APK authentication qualification](alpine-userland-provenance.md#legacy-glx-apk-authentication-qualification)

Both production X11 entrypoints verify the announced SHA-256 values for the
X.Org Server and fbdev source archives before extraction. The X11 layer carries
the upstream archive identities and original license notices. Both production
layer builds and both unbooted ISO manifest fixtures passed. The measured X11
payloads and existing Alpine receipts matched the retained builds.
[X.Org source archive qualification](alpine-userland-provenance.md#xorg-source-archive-qualification)

The AArch64 Ruby runtime builder recorded its 17 Alpine APKs. A small ISO
fixture matched the included Ruby executable, excluded the replaced Rake
file, and produced the same manifest on repeat capture. Earlier manifests
also verified. [Ruby runtime qualification](alpine-userland-provenance.md#ruby-runtime)

The AArch64 Go builder recorded its nine Alpine APKs. A small ISO fixture
matched the included Go executable, excluded the replaced `gofmt`, and
verified the same manifest on repeat capture. [Go toolchain qualification](alpine-userland-provenance.md#go-toolchain)

The AArch64 OpenJDK builder recorded 33 Alpine APK inputs. The ISO fixture
attributed the original `java` launcher, excluded a replaced `javac`, and
reproduced the image manifest. Earlier manifests verified with receipt absent.
[OpenJDK qualification](alpine-userland-provenance.md#openjdk-verification)

Both production Firefox ESR stages recorded their Alpine APK closures
and declared licenses. Receipt replay matched the staged package bytes.
Two small ISO fixtures matched the shipped Firefox executable to its APK
and excluded a deliberately replaced configuration file from the match list.
[Firefox ESR provenance](alpine-userland-provenance.md#firefox-esr-verification)

The Firefox ESR builders authenticate both Alpine indexes and every selected
APK before extraction on AArch64 and x86-64. Signed Alpine 3.22 indexes
resolved to the same package lists as the retained builds. Both architectures
replayed the signed cache offline and preserved the previous stage when
publication failed. Both ISO fixtures attributed Firefox to its authenticated
APK. The AArch64 browser runner mapped the Firefox window and observed the
smoke page drawing.
[Firefox ESR APK authentication qualification](alpine-userland-provenance.md#firefox-esr-apk-authentication-qualification)

The shared publisher in `cea078a6e` also passed the Ruby and nested QEMU
layer fixtures for corrupted-cache refusal, failed publication and offline
rebuilds. The verified archive of these replays is
`~/.local/state/vinix/section18-audit-flush-json.m3PMab/shared-publisher.tar.gz`
with SHA-256 `b71e08da92b83d249e23baa8e44f7959cd2b4cf29ea231bfd576bf8107d0d078`.

The shared browser and Activity Monitor runner also builds with the current
macOS SDK's POSIX declarations.
[Native host SDK qualification](../tests/native-vm-tools/README.md#native-host-sdk-qualification)

The production Python runtime stages recorded 15 source APKs per
architecture with their declared licenses. Independent receipt replay
matched the staged receipts, and both small ISO fixtures matched the
interpreter to its source APK and excluded a deliberately replaced library.
[Python runtime verification](alpine-userland-provenance.md#python-runtime-verification)

The production Python builder verifies the signed Alpine repository indexes
and selected APKs on AArch64 and x86-64 before extracting the runtime. Both
stages rebuilt byte-for-byte with the mirror unavailable and preserved the
previous stage after a forced publication failure.
[Python APK authentication qualification](alpine-userland-provenance.md#python-apk-authentication-qualification)

The AArch64 Chromium stage recorded 182 source APK hashes and declared
licenses. The ISO inventory matched an unchanged resource pack to its
APK and recorded the rewritten browser executable with its own digest.
[Chromium runtime verification](alpine-userland-provenance.md#chromium-runtime-verification)

The production Chromium builder authenticates the Alpine indexes and all
182 selected APKs before extraction. The recorded package selection and
provenance receipt matched the earlier production build.
[Chromium APK authentication qualification](alpine-userland-provenance.md#chromium-apk-authentication-qualification)

The production AArch64 LibreOffice stage recorded 281 source APK hashes and
declared licenses. The ISO fixture matched the executable, license notice,
Writer library and GTK plugin to their source packages and excluded a replaced
interpreter.
[LibreOffice runtime verification](alpine-userland-provenance.md#libreoffice-runtime-verification)

The AArch64 LibreOffice builder verifies both Alpine indexes and all 281
selected APKs before extraction. The verified production build reproduced
the historical package selection, receipt and staged file tree. An unbooted
ISO fixture verified the resulting provenance. The offline check reproduced
the stage and preserved the previous outputs on a forced publication failure.
[LibreOffice APK authentication qualification](alpine-userland-provenance.md#libreoffice-apk-authentication-qualification)

The AArch64 nested QEMU stage recorded 56 source APKs. The ISO fixture
matched both QEMU executables, omitted a deliberately replaced X11 library
from the APK matches, and recorded the copied host firmware separately.
[Nested QEMU system verification](alpine-userland-provenance.md#nested-qemu-system-verification)

The AArch64 QEMU user-mode translator layer records the Alpine packages
for `qemu-x86_64` and `qemu-i386`. An ISO fixture matched both executables
to their APKs. A separate overlay case kept the substituted executable in
the image inventory while omitting its APK byte match.
[QEMU user-mode translator verification](alpine-userland-provenance.md#qemu-user-translator-verification)

The AArch64 QEMU user-mode builder authenticates every selected Alpine APK
before extraction. The translator-only build reproduced the 35 retained
package selections and the provenance receipt. The default build staged 238
authenticated APKs across AArch64, x86-64, and x86. The qualification also
checked that a failed publish restored the previous stage and cache. The
AArch64 guest ran dynamic BusyBox through both shipped translators and ran
the static x86-64 syscall fixture.
[QEMU user-mode APK authentication qualification](alpine-userland-provenance.md#qemu-user-mode-apk-authentication-qualification)

The signed Wine build passed the Win64 console smoke test in an AArch64
Vinix guest. Wine32 now starts its static i386 preloader directly through
QEMU. It reaches Wine startup and encounters an i386 fault before the PE32
smoke program runs.
[Signed Wine runtime qualification](wine.md#signed-wine-runtime-qualification)

The AArch64 nested desktop disk records the pinned Alpine minirootfs in its
initramfs. Readback matched all 88 regular files in the 15-package receipt,
and the disk booted to the user creation screen at 1024×768.
[Nested desktop disk verification](alpine-userland-provenance.md#nested-desktop-disk-verification)

Both production V layers recorded the four Alpine TinyCC APKs and their
declared licenses. The unbooted ISO fixtures matched the original package
files and recorded the patched header separately in the file inventory.
[TinyCC verification](alpine-userland-provenance.md#tinycc-verification)

The V layer builders authenticate the Alpine 3.24 repository index and all
four pinned TinyCC APKs before extraction on AArch64 and x86-64.
[TinyCC APK authentication qualification](alpine-userland-provenance.md#tinycc-apk-authentication-qualification)

The AArch64 developer-tools overlay records source hashes and declared
licenses for its 77 Alpine APKs. A production replay reproduced its receipt,
and an unbooted ISO check matched packaged developer tools to their APKs.
[Developer-tools overlay verification](alpine-userland-provenance.md#developer-tools-verification)

The AArch64 developer-tools builder authenticates both signed Alpine indexes
and all 77 selected packages before extraction. The build reproduced the
historical package selection and APK provenance receipt with a cold cache
and again offline. A forced publication failure preserved the existing stage
and selection. The unbooted production ISO verified the receipt and 8,043
initramfs entries.
[Developer-tools APK authentication qualification](alpine-userland-provenance.md#developer-tools-apk-authentication-qualification)

The production AArch64 Hyprland stage recorded source hashes and declared
licenses for 147 Alpine runtime APKs. The unbooted ISO fixture matched
Hyprland and foot to their APKs and recorded the rebuilt Aquamarine backend
with its own image digest.
[Hyprland verification](alpine-userland-provenance.md#hyprland-verification)

The AArch64 Hyprland builder authenticates both Alpine indexes and all 198
distinct APKs before extracting the runtime or build sysroot. A cold build
preserved the historical selections, and an offline rebuild reproduced the
stage bytes and modes. A forced publication failure restored the prior
stage and selections. The unbooted ISO fixture matched Hyprland and foot
to the signed inputs and verified the rebuilt Aquamarine digest.
[Hyprland APK authentication qualification](alpine-userland-provenance.md#hyprland-apk-authentication-qualification)

The AArch64 Docker layer records the resolved runtime APKs and the BusyBox
APK used in the offline test image. The dedicated ISO fixture verified
five installed runtime binaries and the nested BusyBox executable against
their APKs, and separately hashed the launcher and generated test image.
[Docker runtime verification](alpine-userland-provenance.md#docker-runtime-verification)

The AArch64 Docker builder authenticates both Alpine indexes and all 15 APKs
before extracting the runtime or smoke-image dependencies. Cold and
offline rebuilds reproduced the historical selections, receipt and output.
The unbooted ISO verified the runtime and the BusyBox binary in the offline
image, and a forced publication failure restored the prior stage and selections.
[Docker APK authentication qualification](alpine-userland-provenance.md#docker-apk-authentication-qualification)

The authenticated AArch64 Docker daemon answered its local API and imported
the offline BusyBox image. A kernel fix let runc re-execute its fully sealed
memfd while keeping ordinary executable-write exclusion on both guest
architectures. Container startup then reached an outstanding procfs
`openat2` compatibility requirement.
[Authenticated Docker runtime qualification](alpine-userland-provenance.md#authenticated-docker-runtime-qualification)

The AArch64 Minecraft support layer records its 55 Alpine package inputs
and declared licenses. The ISO fixture matched stock gcompat and software
Mesa files to their APKs and verified the separate OpenJDK receipt.
[Minecraft support library verification](alpine-userland-provenance.md#minecraft-support-library-verification)

The `alpine-provenance verify-index` workstation command checks a saved APK v2
repository index against an independently pinned Alpine public key. With both
OpenSSL and LibreSSL it authenticated the retained Alpine 3.21 AArch64 `main`
and `community` indexes and matched the unpacked `APKINDEX` digests. The tests
rejected wrong keys, tampering, and unsigned indexes.
[Signed Alpine index verification](alpine-userland-provenance.md#signed-repository-index-verification)

The opt-in `alpine-resolve --signed-index` mode reads package metadata directly
from authenticated APK v2 archive bytes. OpenSSL and LibreSSL runs checked
both retained AArch64 repositories and reproduced the 55-package Minecraft
selection byte for byte. The CLI rejected mixed signed and raw inputs and
emitted no manifest after rejection of the second repository.
[Signed Alpine resolution qualification](alpine-userland-provenance.md#signed-repository-resolution-qualification)

The AArch64 Minecraft support builder authenticates both Alpine indexes
before replacing the package stage. The production replay reproduced the
retained 55-package selection and preserved the previous stage after a wrong
key pin or altered index. The unbooted ISO replay matched packaged gcompat
and Mesa files and kept the OpenJDK provenance separate.
[Signed Minecraft build qualification](alpine-userland-provenance.md#signed-minecraft-build-qualification)

The AArch64 Minecraft builder authenticates every selected APK before
replacing the stage. The production replay checked the signed-index
identity, RSA signature and payload hash for all 55 retained APKs.
The fixtures rejected a substituted APK, an altered payload and a forged
signature. The unbooted ISO manifest replay passed.
[Minecraft APK authentication qualification](alpine-userland-provenance.md#minecraft-apk-authentication-qualification)

The AArch64 and x86-64 network-tools builders verify the pinned Alpine
indexes and authenticate all 39 selected APKs per architecture before
extraction. Both retained layer replays matched the previous staged
contents and preserved the published stage when a cached index or package
failed authentication. On macOS, both also preserved the previous stage
and companion files after publication was deliberately refused.
Each unbooted layer ISO matched 371 installed files to its authenticated APKs.
[Network tools APK authentication qualification](alpine-userland-provenance.md#network-tools-apk-authentication-qualification)

The AArch64 Go builder authenticates both Alpine indexes and all nine
selected APKs before extraction. The build matched the previous stage and
provenance receipt, and preserved them when input verification or macOS
publication failed. An offline rebuild used the authenticated cache.
The unbooted ISO inventory traced the Go compiler to its source APK.
[Go APK authentication qualification](alpine-userland-provenance.md#go-apk-authentication-qualification)

The AArch64 Ruby builder authenticates both Alpine indexes and all 17 APKs
in its curated package list before extraction. The official signed snapshot
kept the same package names and order as the historical build, with seven
package version changes. Both stages passed the AArch64 Ruby smoke test.
The unbooted ISO inventory attributed the Ruby interpreter to its
authenticated APK.
[Ruby APK authentication qualification](alpine-userland-provenance.md#ruby-apk-authentication-qualification)

The AArch64 OpenJDK builder authenticates both Alpine 3.24 indexes and all
33 selected APKs before extraction. The signed replay matched the retained
stage and receipt, and the unbooted ISO inventory attributed `java` to its
authenticated package. The disposable AArch64 guest passed the OpenJDK
smoke suite with its documented root W^X compatibility request.
[OpenJDK APK authentication qualification](alpine-userland-provenance.md#openjdk-apk-authentication-qualification)

The AArch64 nested QEMU system layer verifies both Alpine indexes and all
56 selected APKs before extraction. The authenticated inputs reproduce the
retained stage and receipt. The unbooted ISO attributed the QEMU binaries
to Alpine and recorded the host-supplied UEFI firmware separately. A
disposable AArch64 guest checked both binaries and a QCOW2 image.
[Nested QEMU system APK authentication qualification](alpine-userland-provenance.md#nested-qemu-system-apk-authentication-qualification)

The AArch64 nested QEMU layer also binds the host-supplied firmware code,
variables template and accompanying EDK II notice into the ISO manifest.
Default and explicit-override production stages passed unbooted ISO
verification. The fixture refused five altered firmware or notice inputs
and reopened an earlier ISO that predates the receipt.
[Nested QEMU firmware provenance qualification](alpine-userland-provenance.md#nested-qemu-firmware-provenance-qualification)

Both rebuilt firmware stages also started the inner Vinix guest and completed
a guest-initiated QMP shutdown. A checker matched the exact outer boot module
to each reviewed receipt and rejected an altered notice, an unrelated receipt,
and duplicate or missing receipts.
[Firmware receipt runtime qualification](qemu-nested.md#firmware-receipt-runtime-qualification)

The full AArch64 nested runner boots plain USTAR on disposable media. The
same retained kernel booted both the authenticated and legacy QEMU stages,
and both inner guests reported success and shut down. Gzip-compressing the
same outer archive reproduced the older kernel's startup panic. The runner
also passed with a newer kernel.
[Nested boot qualification](qemu-nested.md#nested-boot-qualification)

The system update reviewer passed for both signed fixture architectures.
It checked the exact release tag and source commit, matched the whole ISO and
inventory to signed checksums, and reproduced the review fingerprint.
[System update review qualification](system-update-review.md#qualification)

Both signed asset shapes passed staging and cold-cache revalidation on macOS.
The checks exercised cancellation, a competing destination, corruption and
insufficient space. The staged cache remained verifiable after the original
download moved away. [Signed candidate staging](system-update-review.md#qualification)

The AArch64 and x86-64 UEFI fixtures booted the original, candidate and
restored original release through the same read-only `boot.iso`. With a fresh
challenge for each boot, the workstation checked the ordinary account's
receipt against the release, image identity and init bytes in the signed inventory.
The workstation rejected old challenges, a receipt for an unselected
generation and a stale image identity. The retained ISOs still matched
their signed digests. [Optical trial qualification](system-update-review.md#aarch64-optical-trial-qualification)

The signing implementation in revision `41d61ddf7` passed the signature and
asset tampering controls and the local prepared-release fixture. The fixture
verified the AArch64 and x86-64 ISO checksums, rejected a modified detached
signature, and checked the bytes handed off to the simulated GitHub release.
It used a disposable Ed25519 key and removed its private half before
publication. The workspace is `~/.local/state/vinix/section18-release-signatures-final`.
The verified adjacent `.inventory.json` has SHA-256
`23339339aacd35b80bbbdc2baf7f5c335f4442f435603cf5768b658dd9e075dc`.

The five unsigned package and release-note cases also passed. The workspace
`~/.local/state/vinix/section18-release-unsigned-regression` has a verified
adjacent inventory with SHA-256
`c8625f13ec91476d8d41ea6d7d6228dc14137b2565f3929485acd581c5688c3b`.
