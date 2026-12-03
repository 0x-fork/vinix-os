# Screen sharing

An ordinary graphical login can share its desktop with one viewer at a time.
The compositor uses a private Unix socket. OpenSSH authenticates the remote
login and encrypts the connection to the machine.

1. On Vinix, open the taskbar's **Capture** menu, then choose **Screen sharing**
   and **Invite an SSH viewer**. Capture may be in the hidden icons menu.
2. On the viewer's machine, open an SSH tunnel using the same Vinix account.
   In this example, `1000` is the UID of the graphical account. Run `id -u` on
   Vinix to find that account's UID. Enable local forwarding for the selected
   account with both `AllowTcpForwarding local` and
   `AllowStreamLocalForwarding local` in its `Match User` block. This also
   authorizes client-initiated TCP forwarding for that account on the
   packaged OpenSSH build.
   [OpenSSH server configuration](https://man.openbsd.org/sshd_config#AllowStreamLocalForwarding)

   ```sh
   ssh -N -L 127.0.0.1:5901:/run/user/1000/vinix-session.1000/screen-share user@vinix
   ```

3. Connect an RFB 3.8 viewer to `127.0.0.1` on port `5901`. On Vinix, select
   **Share screen** for view-only access, **Share screen (15 min)** for
   timed view-only access, or **Share with control (5 min)** to give this
   viewer keyboard and pointer access to your open application windows for
   five minutes from approval. The sharing panel counts down the two-minute
   invitation while it waits for an SSH viewer. Once a viewer connects, the
   approval prompt counts down its own 30-second deadline. The prompt closes
   at that deadline, or if the viewer disconnects or sends data before
   approval. Use a fresh invitation to reconnect.
4. The red taskbar badge counts down the current control grant. Move the
   local pointer or press a local key to take control back before the five
   minutes end. The viewer stays connected in view-only mode after
   either the local takeover or the deadline. Input from the viewer leaves
   the deadline fixed. Select the red taskbar badge to see **Control returned.
   Still sharing.** The panel keeps this status visible during audio transfers.
   A new control grant requires a fresh invitation and local approval.
   To end sharing, choose **Stop sharing**. **Super+L** or **Switch user**
   also ends the share before handing the seat to the password greeter.
   Resuming the session requires its account password and a new invitation.

Timed viewing ends 15 minutes after local approval, even while the viewer
is receiving frames. The deadline closes the viewer connection, revokes
clipboard and file transfers, closes their local dialogs, and stops viewer
audio. Select the taskbar badge to see how much viewing time is left. Both
countdowns show minutes and seconds and keep one second visible until the
grant reaches its deadline.

On an active view-only share, choose **End in 5 min** in the local sharing
panel while the share is untimed or has more than five minutes left. For an
untimed share, you can also choose **End in 15 min**. The countdown starts
when you choose a limit. The viewer stays connected and a paused video
stays paused. At expiry the compositor closes the viewer and revokes any
remaining transfers.

During view-only sharing, open the red taskbar badge and choose **Pause
video**. The viewer can keep the frames already delivered, and desktop
changes stay local until you choose **Resume video**. If a framebuffer
update was already being written, pausing closes the connection before any
more of it can be sent. Start a new invitation to reconnect in that case.
The original viewing deadline, session lock and display privacy controls
still apply while paused. Clipboard, file and audio transfers retain their
independent local consent controls.

The viewer sees the last shared picture while a system file picker is open.
This covers an application's Open, Save or folder chooser and the sharing
pickers for sending and saving files. An update prepared before the picker
opened can finish. The compositor holds back new video until it has redrawn
the whole desktop after the last picker closes. Opening a picker returns a
viewer with control to view-only mode. A locally paused video stays paused
until you choose **Resume video**.

Choose **Cancel all transfers** in the local sharing panel to revoke every
pending clipboard, file and audio transfer in one action. This discards
unsaved incoming content and stops viewer audio. The same view and its
deadline stay active, including a paused video. If a clipboard message was
already partly written, the compositor disconnects the viewer to avoid
sending another message into that partial response. Any new transfer needs
fresh local consent.

The share closes when the display blanks, its dimensions change, an application
takes over the physical display, or the desktop exits. It streams the composed
desktop at up to 640 × 480 and five frames per second. The viewer can see the
whole desktop. In control mode they can type, click, scroll, drag, and use
window chrome. Sharing controls, the greeter, the Start menu, and system file
choosers require local input.

## Review sharing activity

Read the session journal from the graphical account to review sharing activity.

```sh
vinix-diagnostics show --session --current-boot --component screen-share
vinix-diagnostics export --session --current-boot --kind screen_share_handshake_completed
vinix-diagnostics export --session --current-boot --kind screen_share_control_expired
vinix-diagnostics export --session --current-boot --kind screen_share_view_expired
vinix-diagnostics export --session --current-boot --kind screen_share_view_limited
vinix-diagnostics export --session --current-boot --kind screen_share_video_paused
vinix-diagnostics export --session --current-boot --kind screen_share_video_resumed
vinix-diagnostics export --session --current-boot --kind screen_share_transfers_cancelled
vinix-diagnostics export --session --current-boot --kind screen_share_viewer_disconnected
vinix-diagnostics export --session --current-boot --kind screen_share_stopped_display_resize
vinix-diagnostics export --session --current-boot --kind screen_share_handshake_timed_out
vinix-diagnostics export --session --current-boot --kind screen_share_write_stalled
vinix-diagnostics export --session --current-boot --kind screen_share_protocol_rejected
vinix-diagnostics export --session --current-boot --kind screen_share_stopped_session_end
vinix-diagnostics export --session --current-boot --kind screen_share_stopped_display_handoff
vinix-diagnostics export --session --current-boot --kind screen_share_file_send_cancelled
vinix-diagnostics export --session --current-boot --kind screen_share_file_receive_expired
```

`screen_share_started` marks local approval, before the viewer completes the
RFB handshake. `screen_share_handshake_completed` records one completion when
the server finishes writing the initialization response to the approved
viewer socket. `screen_share_control_granted` records approval with keyboard
and pointer access. `screen_share_control_revoked` marks the return to
view-only access or the end of an approved share that still had control.
`screen_share_control_expired` follows the revocation when the five-minute
deadline returns a live share to view-only. It has the same zero PID and
detail fields as the other sharing events.
`screen_share_view_limited` records each local decision to set or shorten
the deadline on an already approved view-only share.
`screen_share_video_paused` and `screen_share_video_resumed` record successful
changes from the local sharing panel. Pausing during a partial frame records
the local stop. Filter the export by either video event for a count.
`screen_share_stopped` marks the end of an approved share observed by the
compositor. It is followed by one of these events when the compositor can
attribute the stop.

| Event | When recorded |
| --- | --- |
| `screen_share_stopped_locally` | The local user chooses **Stop sharing**, pauses a framebuffer update that has started writing, or cancels all transfers during a partial clipboard write |
| `screen_share_viewer_disconnected` | An approved viewer socket returns EOF or a closure error while the server checks the connection, reads, or writes |
| `screen_share_stopped_session_switch` | The desktop ends sharing before requesting the greeter from **Super+L** or **Switch user** |
| `screen_share_stopped_display_privacy` | The desktop ends sharing for display blanking or a sleep request |
| `screen_share_stopped_display_resize` | A valid framebuffer has a different width or height from the one approved for this share |
| `screen_share_handshake_timed_out` | An approved connection reaches its handshake deadline before accepting the client's initialization message |
| `screen_share_write_stalled` | An outgoing RFB write would block after ten seconds without write progress |
| `screen_share_protocol_rejected` | After approval, the RFB server closes the connection on incompatible negotiation or an invalid client message |
| `screen_share_stopped_session_end` | The compositor ends the desktop session for logout, shutdown, restart, or compositor reload |
| `screen_share_stopped_display_handoff` | The compositor releases the display to an exclusive application |
| `screen_share_view_expired` | Timed view-only sharing reaches its deadline while the viewer is still connected |

Invalid local framebuffers and unattributed teardown use the generic stop
record. An invitation that ends before approval creates no stop record.
When an application refuses a session-end request, the share stays active.
After a resize, timeout, or protocol rejection, sharing can start again
after a fresh invitation and approval.

The compositor records successful local transfer approvals as separate event
types. Each approval authorizes one send or one incoming transfer.
The panel records an explicit cancellation when it revokes a pending
transfer. **Cancel all transfers** records one event for the whole action.
A send gets a completion record after the server writes the full
response to the authenticated file-transfer socket. Saving an incoming file
records success at the destination chosen in the local picker. An audio
completion records that the playback worker drained the clip for a live
grant. The desktop can observe this even if its upload reply is still queued.
An audio playback failure records an unsuccessful worker exit while the
approved clip and both connections are still active.
An outgoing clipboard record marks the full clipboard payload written to the
viewer socket. An incoming record marks the local **Copy viewer text** action
after the text reaches the session clipboard as sensitive data.

| Event | When recorded |
| --- | --- |
| `screen_share_clipboard_send_approved` | Send clipboard text |
| `screen_share_clipboard_receive_approved` | Allow incoming clipboard text |
| `screen_share_file_send_approved` | Confirm the file picker to offer a file |
| `screen_share_file_receive_approved` | Allow one incoming file |
| `screen_share_audio_receive_approved` | Allow one incoming audio clip |
| `screen_share_clipboard_send_cancelled` | Cancel a pending clipboard send |
| `screen_share_clipboard_receive_cancelled` | Cancel a pending clipboard receive or discard received text |
| `screen_share_file_send_cancelled` | Cancel a file offer or an in-progress download |
| `screen_share_file_receive_cancelled` | Cancel a pending upload or discard an unsaved incoming file from the sharing panel |
| `screen_share_audio_receive_cancelled` | Cancel a pending or playing audio clip |
| `screen_share_transfers_cancelled` | Cancel all transfers while at least one transfer is pending |
| `screen_share_clipboard_send_expired` | The approved send reaches its clipboard deadline |
| `screen_share_clipboard_receive_expired` | The clipboard deadline clears an active receive or unclaimed text |
| `screen_share_file_send_expired` | The approved file offer or download reaches its deadline |
| `screen_share_file_receive_expired` | The inbound deadline ends an approved upload or clears an unsaved file |
| `screen_share_audio_receive_expired` | The approved audio upload reaches its deadline before playback begins |
| `screen_share_file_send_completed` | Finish writing the response to the file-transfer socket |
| `screen_share_file_receive_saved` | Publish an incoming file at the locally chosen destination |
| `screen_share_audio_playback_completed` | Observe that the active worker drained an approved audio clip |
| `screen_share_audio_playback_failed` | Observe that the active worker exited unsuccessfully before playback completed |
| `screen_share_clipboard_send_completed` | Finish writing approved text to the RFB viewer socket |
| `screen_share_clipboard_receive_copied` | Install received text after **Copy viewer text** |

Each record uses the fixed component, event type, timestamps, boot identity
and schema version, with both the PID and numeric detail fields set to zero.
Expiry records require a connected viewer at the deadline check and a live
transfer socket when a file or audio exchange is in progress.
Export contains counts by event type. Transfer records omit clipboard text,
paths, filenames, audio bytes, and payload lengths. Recording is best effort,
so the compositor can still revoke access when the session journal is unavailable.
[Session journals](system-diagnostics.md)

## Clipboard text

Use the red taskbar badge to open the sharing panel during a view-only share.
The local session must allow app clipboard access.

- Copy text on Vinix and select **Send clipboard text** to send it once.
  This action is available for ordinary text in the current clipboard.
  While a send is pending, **Cancel clipboard send** discards the queued text.
  The viewer can continue watching and a separate receive can still complete.
  If a clipboard packet is already partly sent, cancellation closes the viewer
  connection to protect the remaining text.
- Select **Receive viewer text**, then have the viewer copy and send text
  using its clipboard-sharing feature. While waiting, **Cancel clipboard
  receive** revokes the request. After text arrives, select **Copy viewer
  text** to put it in the local clipboard or **Discard viewer text** to
  clear it. An already approved outgoing send and the viewer stream can
  continue when a receive is canceled. If Vinix has only partly written the
  Extended Clipboard request, cancellation closes the viewer connection to
  avoid leaving a partial message on the stream. Copied viewer text is
  sensitive and excluded from clipboard history and later sends.

Viewers that negotiate RFB Extended Clipboard can transfer up to 4 KiB of
plain UTF-8 text, counted after line endings are normalized. An announced viewer
clipboard can be requested when you select **Receive viewer text**. Viewers
using the original RFB clipboard can transfer up to 4 KiB of printable Latin-1.
Both formats accept tabs and line breaks within the limit. Each transfer
expires after 30 seconds. Closing the panel, locking the session, taking back
control, or losing the viewer connection cancels pending text.
[Extended Clipboard specification](https://github.com/rfbproto/rfbproto/blob/master/rfbproto.rst#extended-clipboard-pseudo-encoding) · [Original RFB clipboard message format](https://www.rfc-editor.org/rfc/rfc6143.html#section-7.5.6)

## Send a file

During a view-only share, open the red taskbar badge and select **Offer a
file**. Choose one regular file up to 8 MiB in the local picker and confirm
the offer. Vinix opens that file and accepts one download by the same
ordinary account through a private Unix socket. The peer chooses the
destination filename. A fresh output directory keeps the download separate
from the viewer's existing files.

On the viewer's machine, create a private directory and forward the file
socket in a second terminal. Use the same Vinix UID and account as for the
viewer. Keep the existing viewer connected.

```sh
receive=$(mktemp -d)
echo "$receive"
ssh -N -L "$receive/file.sock:/run/user/1000/vinix-session.1000/screen-share-file" user@vinix
```

After the local user confirms the offer, use the printed directory in
another terminal and choose a filename.

```sh
receive=/path/printed/by/mktemp
curl -q --fail --http1.0 --max-time 60 --remove-on-error --noproxy '*' \
    --unix-socket "$receive/file.sock" --output "$receive/saved-file" http://localhost/file
```

The offer lasts up to 60 seconds. **Cancel file offer**, disconnecting the
viewer, locking, or stopping the share closes both the offer and any
in-progress download. A failed or interrupted attempt requires a fresh local
offer. [OpenSSH local forwarding](https://man.openbsd.org/ssh#L) · [curl download options](https://curl.se/docs/manpage.html#--unix-socket)

## Receive a file

During a view-only share, open the red badge and select **Receive a file**.
The viewer can send one file up to 8 MiB over a second SSH forward to the
upload socket. Keep the viewer connected and use the same account and UID
as the desktop. In the example, the desktop UID is `1000`.

```sh
send=$(mktemp -d)
echo "$send"
ssh -N -L "$send/upload.sock:/run/user/1000/vinix-session.1000/screen-share-upload" user@vinix
```

In another terminal on the viewer's machine, use the printed directory and
the path of the regular file to send.

```sh
send=/path/printed/by/mktemp
curl -q --fail --http1.0 --max-time 60 --noproxy '*' \
    --unix-socket "$send/upload.sock" --header 'Expect:' \
    --data-binary '@/path/to/file' http://localhost/file
```

The upload socket accepts one request within 60 seconds. The file stays in
memory until the local user selects **Save received file**, opens a folder
that only they can write to and enters a new filename. Vinix publishes the
file with owner-only permissions and refuses existing destinations. The
remote side supplies the bytes. The local picker supplies the path and name.

An unsaved file expires after 60 more seconds. Canceling the incoming file or
save picker, locking, disconnecting the viewer, or stopping the share discards it.

## Play one audio clip

During a view-only share, open the red badge and select **Allow one audio
clip**. Keep the panel and the viewer connection open. For 30 seconds, the
desktop accepts one upload from the same SSH account. The clip plays through
the active seat’s default sound output. It can contain up to two seconds
(384,000 bytes) of signed 16-bit little-endian stereo PCM at 48,000 Hz.

Prepare the raw clip on the viewer’s machine. For example, use FFmpeg to
convert the first two seconds of an existing audio file.

```sh
ffmpeg -i clip.wav -t 2 -f s16le -ac 2 -ar 48000 clip.pcm
```

In a second terminal, forward the private audio socket. Use the same account
and UID as the viewer. Copy the printed directory path for the upload command.

```sh
send=$(mktemp -d)
echo "$send"
ssh -N -L "$send/audio.sock:/run/user/1000/vinix-session.1000/screen-share-audio" user@vinix
```

Upload the clip after the person at the Vinix desktop allows it.

```sh
send=/path/printed/by/mktemp
curl -q --fail --http1.0 --max-time 40 --noproxy '*' \
    --unix-socket "$send/audio.sock" --header 'Expect:' \
    --data-binary '@clip.pcm' http://localhost/audio
```

The desktop first receives the complete clip in memory. An isolated worker
opens the active seat’s `/dev/dsp` with the same fixed format as the package
audio output portal. A successful request returns HTTP 204 after playback
drains. Each retry requires fresh local consent.

**Cancel viewer audio**, closing the panel, locking or leaving the desktop,
taking back control, display blanking and either connection dropping revoke
the transfer. The worker halts queued PCM when it observes revocation.

## Verification

```sh
v -gc none -manualfree -enable-globals -path '@vlib|@vmodules|.' test desktop/remoteshare
desktop/tools/test-window-experience.sh screen_share_clipboard screen_share_input screen_share_diagnostics
```

The socket tests exercise the permission mode, one-shot listener, approval,
denial and consent expiration, fragmented RFB handshake and commands,
view-only input handling, the ordered control queue and local revocation,
pixel format negotiation, display-size revocation, stalled connections, and
bounded clipboard encoding, consent and revocation. They cover both limits
on untimed viewing. The Extended Clipboard cases exercise fragmented UTF-8
messages, one-shot request and reply, viewers
with and without explicit capabilities, invalid encodings, oversized
decompressed payloads, and removal of expired or revoked transfers. They cover
connection teardown after canceling a partly sent clipboard packet. The file
test uses curl
to read the selected file, checks that replacing its pathname leaves the
offer pinned to the opened file, and checks request rejection, expiry and
one-shot delivery. The compositor tests
check application dispatch, release of mouse capture, local-only shell and
sharing controls, explicit installation of sensitive clipboard text, and the
local file picker confirmation and display-off revocation. They check that
canceling outgoing text preserves incoming consent and keeps the picture on
the same viewer connection. They also verify the file-transfer and clipboard
cancellation labels and their bundled font glyphs in all six languages.
The receiving tests cover actual curl uploads, fragmented and invalid HTTP
headers, expiry, discard, local-only save and refusal to overwrite a file.
The audio tests also check clip length and framing, local-only consent,
listener permissions, and cancellation while receiving.
The diagnostics fixture uses real Unix socket peers and the compositor's local
approval, keyboard, sharing panel, switch-user and display handlers. It checks
event order and scope, observed stop reasons, repeated teardown, resize and
timeout attribution, generic invalid-frame stops, and silence before approval.
It checks that the five-minute local action preserves paused video, updates
the countdown, and records one event for the successful change.

The native interoperability fixture runs a stock LibVNCClient 0.9.15 viewer
against the production RFB server over a same-account Unix socket. Build the
`vncclient` static library with zlib enabled. Supply the source and build
directories as `LIBVNC_SOURCE` and `LIBVNC_BUILD`.
[LibVNCClient 0.9.15 sources](https://github.com/LibVNC/libvncserver/tree/LibVNCServer-0.9.15)

```sh
v -cc clang -gc none -manualfree -enable-globals -path '@vlib|@vmodules|.' \
    -cflags "-I$LIBVNC_SOURCE/include -I$LIBVNC_BUILD/include" \
    -ldflags "$LIBVNC_BUILD/libvncclient.a -lz" \
    -o /tmp/vinix-extended-client tests/remote-screen-sharing/extended-client.c.v
/tmp/vinix-extended-client
```

Run the socket and credential integration check with a built Vinix kernel.
The suite accepts `aarch64` and `x86_64` and uses the hardware-platform suite's
cross-compiler configuration.

```sh
v -path '@vlib|@vmodules|tests/hardware-platform' run tests/remote-screen-sharing/run.v \
  --arch aarch64 --kernel /path/to/kernel/bin/vinix --state-dir /path/to/results
```

The guest runs the production sharing server as UID 1000. It verifies that a
UID 0 socket peer is refused even when it can reach the endpoint. It then
approves a same-account peer, checks the RFB framebuffer bytes and control
events, and verifies that revocation preserves view-only access until the
share is closed. It checks one-shot clipboard transfers and revocation
over the same connection. Once the viewer sees an Extended Clipboard
announcement, the fixture cancels the send and checks that a late request
receives a framebuffer update, while the previously armed receive can still
deliver text to the local account. It also verifies that a local five-minute
limit shortens a 15-minute grant and revokes pending transfers when the new
deadline closes the original viewer connection.

The audio fixture rejects a different UID, revokes a partial upload and
checks that an upload connection closing during playback retires the worker.
It records a subsequent approved clip through VirtIO sound on AArch64 or
Intel HDA on x86-64. Check the WAV to confirm that the approved tone played
and that disconnecting cut the other tone short.

```sh
v -path '@vlib|@vmodules|tests/hardware-platform' run tests/remote-screen-sharing/check-audio.v \
  /path/to/results/screen-sharing/viewer.wav
```

The transport fixture uses the packaged OpenSSH server and a local approval
signal on both architectures. The AArch64 graphical fixture uses QEMU keyboard
and tablet input to approve the view-only share and lock the desktop with
Super+L. It verifies that the viewer receives a composed frame and then EOF
and that the greeter returns. This graphical run used the desktop build from
`f2cfd1d2e`, before clipboard support. The viewer runs inside the guest and
tunnels over loopback. [Packaged OpenSSH fixtures](../tests/remote-screen-sharing/ssh/README.md)

The graphical fixture also runs LibVNCClient on the QEMU host through
packaged OpenSSH in the guest. It checks the local consent gate, compares
the captured desktop to the local display, and verifies the viewer closes
after Super+L. This setup uses one physical machine.
[Third-party viewer fixture](../tests/remote-screen-sharing/ssh/README.md#third-party-client-outside-the-guest)

On 2026-12-01 the host tests passed with manual memory management, the
AArch64 desktop built as a static executable, and the QEMU socket checks
passed on both architectures. The implementation revision, kernel inputs,
guest build receipts, serial logs and `SHA256SUMS` are in
`~/.local/state/vinix/section18-screen-sharing.mh69sA`.

The control fixture passed on AArch64 and x86-64. The updated workspaces
and their verified `.inventory.json` receipts are under `~/.local/state/vinix`.

| Architecture | Workspace | Inventory SHA-256 |
| --- | --- | --- |
| AArch64 | `section18-screen-control-arm64` | `9ccbc0670318b0f672d53b782fe1490849a4b5e768df29e623443229bbb4fa8e` |
| x86-64 | `section18-screen-control-amd64` | `6f6f765b50da78cef882dac37d9677cbed07820d3387e0532b27d9d5db8b7bce` |

The clipboard tests passed on 2026-12-01 with nine native RFB tests, three
headless compositor tests, both focused translation tests, and the production
RFB backend on AArch64 and x86-64 QEMU guests. The workspace
`~/.local/state/vinix/section18-screen-clipboard.Cepn0Q` contains the logs,
kernel checksums, and tested source hashes based on revision
`b7a4e80873d09b6a1d030938a2350534a82dec16`. Its verified sibling
`.inventory.json` receipt has SHA-256
`4c9ffa7702db5de95daf495e4fa157a7e667a9c21f5b26038f1b2e9131f18c95`.

Ten native socket tests and five headless compositor tests passed for the
file offer, clipboard and input paths. The tested source hashes, patch and
logs are under `~/.local/state/vinix/section18-screen-file.iRLgc2`. The
verified sibling `.inventory.json` receipt has SHA-256
`4d817f6bc556a9976b5c4226c727a3410db4c21d0dd1262eea43f5e7a9bd10dd`.

The Unicode clipboard qualification on 2026-12-01 tested revision
`cf6a55fb655b2c67372b37962a79a85ac4d1bead`. Fourteen native RFB tests passed
under AddressSanitizer and UndefinedBehaviorSanitizer. The six clipboard
and two input headless compositor tests passed, as did the production
server checks in AArch64 and x86-64 QEMU guests. A stock LibVNCClient 0.9.15
viewer sent and received UTF-8 over the native Unix socket.

The checked archive `screen-unicode-proof.tar.gz` in
`~/.local/state/vinix/section18-unicode-clipboard` preserves the tested
patch, runner logs, complete guest workspaces, and input checksums. Its
SHA-256 is `b763343ef31504ea712c54ab68fee4ef0bc0a4b678d2163d165033b46147da91`.

### Viewer audio qualification

The December 1, 2026 run tested `885b2188f4b19fabe0a54b8d4309df10e9be8352`.
The screen-sharing socket tests passed under AddressSanitizer and
UndefinedBehaviorSanitizer. The package audio tests and the headless
compositor screen-sharing and input tests passed. Both QEMU guests refused
the other UID, canceled an in-progress clip and played a newly approved clip
after the worker released the device.

| QEMU output | Approved frames recorded out of 12,000 | Canceled frames recorded out of 48,000 |
| --- | ---: | ---: |
| AArch64 VirtIO sound | 12,000 | 1,024 |
| x86-64 Intel HDA | 12,000 | 462 |

The checked archive `screen-audio-verified.tar.zst` in
`~/.local/state/vinix/section18-screen-audio` preserves the complete guest
workspaces, waveform captures, source patch, logs and kernel checksums.
Its SHA-256 is `1ad1757801c26ae242703e814f5a6cd074838199b55aab135ba5e3ed1b238687`.

### Sharing activity qualification

Revision `286842419` passed the macOS headless compositor diagnostics, input
and clipboard tests and the native manual-free journal and RFB suites. The
compositor fixture used real Unix socket peers, input from a keyboard pipe
and the switch-user handler up to the login manager handoff. It checked the
records' order, private file mode, fixed fields and omission of unapproved
viewer traffic. A rebuilt diagnostics command listed all four event kinds.

Logs, the tested CLI and source pins are retained at
`~/.local/state/vinix/section18-screen-share-diagnostics.jH8GnW`. The verified
sibling `.inventory.json` has SHA-256
`b8c92e0bca0d6ae594bd1b2d5d8c688c1be3076c8599c138d9abb3922b5bdc34`.

### Clipboard send cancellation qualification

The December 2, 2026 run tested revision `3f34f73f4`. All 15 native socket
tests and the three headless compositor suites for clipboard, input and
diagnostics passed. The compositor used the local tray action and verified
the cancellation label in all six desktop languages. The partial-packet
case verified that cancellation closes the viewer's connection.

Vinix guests on AArch64 HVF and x86-64 TCG ran the RFB server as UID 1000
against a viewer in the same guest. The viewer received an Extended
Clipboard announcement, then the local controller canceled the send.
Its late clipboard request received no text. The same connection returned
the expected framebuffer bytes and delivered a separately approved inbound
clipboard transfer to the desktop account.

The complete results, source patch and input checksums are retained in
`~/.local/state/vinix/section18-screen-cancel.xIu802`. The verified sibling
`.inventory.json` has SHA-256
`70e62f1d24799e261861b2867cd7b91fc3bd0ba49153196a22738c49096ee915`.

### Transfer approval journal qualification

Revision `f324c62f0` passed all ten native headless compositor cases. The
clipboard, file and audio tests checked exact event counts at the local
approval points. Attempts made with the panel closed, remote pointer input,
and repeats while a transfer was pending left those counts unchanged. The
tests checked owner-only journal permissions and the fixed fields against
fixture text, file names and payloads.

The RFB transport suite and all 13 manual-free journal tests also passed.
The compositor suites used a private RAM-backed staging directory after the
standard wrapper ran out of disk scratch space. The source patch, input
hashes and logs are in `~/.local/state/vinix/section18-share-transfer-audit.7RSd6W`.
The verified sibling `.inventory.json` has SHA-256
`04a8a566aaae3f2bbe5c9786eb6a38452a69cc7d465444cac8d353ceb36a9d9d`.

### Transfer cancellation journal qualification

Revision `c165a2727` passed all ten headless compositor cases. The tests
used the panel controls to cancel a pending Extended Clipboard send, an
in-progress download, an unsaved incoming file and a waiting audio
grant. Each action contributed one record and repeating it added no
records. Remote input and automatic cleanup left the cancellation counts
unchanged. The private records used mode `0600`, the fixed
`screen-share` component and zero PID and numeric detail. Tests checked
that private text and file details stayed out of records and aggregate
export.

All 15 native RFB transport tests, 15 manual-free journal tests and the
legacy event compatibility test passed. The existing transport scenario
passed on AArch64 HVF and x86-64 TCG with the retained screen-sharing
kernels. Both guests exercised clipboard and audio revocation, then
powered off.

The commands, source patch, input hashes, compiled guest workspaces and
logs are in `~/.local/state/vinix/section18-share-cancellation-journal.8dNKm9`.
The verified sibling `.inventory.json` has SHA-256
`25b99bf5e180a4110d45ea9f4f6d04bd6ee0d1b050c04829d02e69c0471c0b78`.

### File transfer outcome qualification

Revision `98a6792d7` passed all ten headless compositor cases. The file
cases checked one completion after the full outgoing response and one save
record after a binary upload was saved through the local picker. Rejected
requests, incomplete sends, occupied destinations, cancellation and display
shutdown produced zero success records. The journal used mode `0600`, the
fixed `screen-share` component and zero PID and numeric detail. The tests
checked that the journal and count-only export omitted paths, filenames
and file contents.

All 15 native RFB transport cases, 15 heap-tracked manual-free journal
cases and the legacy event compatibility case passed. The packaged OpenSSH
transfer fixture passed on AArch64 HVF and x86-64 TCG. Both guests checked
one-shot downloads, local approval before saving uploads and permission
denial for the second authenticated account.

The commands, source patch, input checksums and complete guest workspaces
are in `~/.local/state/vinix/section18-share-file-outcomes.aZYAF1`. The
verified sibling `.inventory.json` has SHA-256
`eb389903ee19c07fae656416ad71cb7e48d79dcb43957c7eac6e8972f40bdd03`.

### Viewer audio playback journal qualification

Revision `e8c2b527b` passed 16 native transport cases, 15 heap-tracked journal
cases, the legacy event compatibility case, and 10 headless compositor cases.
The response-queue test reported one playback completion while the HTTP reply
was still blocked. Worker failure and local revocation produced zero
completions.

The direct AArch64 VirtIO sound and x86-64 Intel HDA guests each recorded
all 12,000 approved frames and only a short prefix of the disconnected
sender’s clip. Both guests checked that only the completed playback signaled
an outcome.

The graphical OpenSSH fixtures on both architectures checked one completion
in the owner-only journal after playing one clip and locking during the next.
The record used the fixed `screen-share` fields with zero PID and numeric
detail. Both recordings contained the approved tone and no frames from the
locked clip’s tail. The initial x86-64 run reached public-key acceptance
before its forwarding deadline expired. The final fixture passed with a
longer, bounded SSH setup window.

The source patch, checksums, desktop builds, boot workspaces and captured
audio are in `~/.local/state/vinix/section18-audio-playback-journal.mbiMnX`.
The verified sibling `.inventory.json` has SHA-256
`a39692ef981746f10f118089c39bab123c61c2ace612c26953e15a53f9089700`.

### Clipboard outcome journal qualification

Revision `d2e77e91e` passed all 18 native RFB transport cases, 15
heap-tracked journal cases, the legacy event compatibility case and ten
headless compositor cases. A fresh diagnostics build recognized both result
events. The transport tests forced a stalled partial write, then completed it
once while the viewer disconnected. Expiry, cancellation and a closed viewer
before the write yielded zero completions.

The headless desktop checked one record per completed legacy or Extended
Clipboard send and one after the user explicitly copied the viewer text into
the sensitive session clipboard. An Extended Clipboard announcement, a late
request after cancellation, automatic revocation and a repeated local action
left the outcome counts unchanged. The owner-only journal used the fixed
`screen-share` fields with zero PID and numeric detail. Its rows and aggregate
export excluded the fixture text.

The direct RFB fixture passed as an ordinary account on AArch64 HVF and x86-64
TCG. Both guests checked the legacy and Extended payloads, duplicate requests
and cancellation. The source patch, reusable input checksums, focused test
logs and complete guest workspaces are in
`~/.local/state/vinix/section18-clipboard-outcomes.xBCcQP`. The verified sibling
`.inventory.json` has SHA-256
`d9ac87ca79d5b967b9d0de1bc56a4ec87f27303929f2b68cfe32de8ed15cd5d5`.
The sibling `.compositor-regressions.log` also contains the remote input and
journal lifecycle cases. Its SHA-256 is
`b5d7f71fe998bedd5aa83dcea502bb632aabb47cb76b0b29b23098544a0900cd`.

### Clipboard receive cancellation qualification

Revision `d1b10c20d` passed all 20 native RFB cases, 18 heap-tracked journal
cases, the legacy event compatibility check, and 11 headless compositor
cases. A fresh diagnostics command listed the new event. The compositor
verified the waiting and discard labels, checked the waiting label in all
six desktop languages, and counted one private event per explicit dismissal
of an active receive. Viewer input, expiration, panel closure, and repeated
actions left the counts unchanged. The journal and its count-only export
kept the fixture text private.

The native transport tests canceled a partly received message, cleared its
buffer, and drained the remaining bytes while preserving the outgoing text
and framebuffer delivery. A partly written Extended Clipboard request
closed the viewer connection. Ordinary-account RFB peers on AArch64 HVF
and x86-64 TCG discarded a late Extended Clipboard reply and completed
an independent Unicode send. They continued receiving pixels and discarded
received text after fresh consent. The first guest fixture requested its
second frame inside the server's 200 ms frame interval. Both final replays
passed after correcting the fixture.

The complete feature archive matched the retained sources, test logs
and guest workspaces. It is
`~/.local/state/vinix/section18-clipboard-receive-cancel.BMh2Ka.tar.gz` with SHA-256
`f8556198c7bad1b74538a224c90aa082628b13bbbbfaebb80b1964bda1c7b506`. The sibling
`.compositor-regressions.log` includes the remote-input and journal lifecycle
checks and has SHA-256
`4c291bb67953b06c083e6ad3b4d7bb9b183e7c03e41ac28530a432185dbc54f7`.

### RFB handshake qualification

Revision `f3983b195` passed 21 native RFB cases, 18 heap-tracked journal
cases and both event compatibility cases. The transport checked a partial
handshake that expired, a peer that closed before the final write, and EOF
discovered after a complete write in the same tick. The native upload socket
regression passed after shortening the fixture directory to fit the Unix
socket address. A fresh diagnostics command listed the new event.

The headless compositor recorded approval, then one completion after the
initialization response reached the approved viewer socket. It checked the
fixed component and zero numerical fields, rejected early viewer input,
and recorded later control revocation and stopping in order. An approved
viewer that closed before initialization produced only approval and stop
records.

Ordinary-account RFB fixtures passed on AArch64 HVF and x86-64 TCG. They
verified foreign-account refusal, one completion after the initialization
response, and expiry during a second partial handshake. Framebuffer delivery,
clipboard transfer and audio playback also passed.

The private archive matched the source patch, focused native and compositor
logs, input hashes and both guest workspaces. It is
`~/.local/state/vinix/section18-screen-share-handshake.osA0iq.tar.gz` with SHA-256
`03dc61f573ba357bffef9a6a285b5898f65ed2e3a30e0b145114b7fb5cef0d65`.

### Screen sharing stop attribution qualification

Revision `705f87bb3` passed 21 native RFB cases, 21 heap-tracked journal
cases and three event compatibility cases. The transport distinguished
socket closure during the final handshake write and EOF after a complete
write from timeouts and framebuffer resizing. A new diagnostics binary
listed all four reason kinds, and legacy numeric records remained readable.

All 11 headless compositor cases passed. In the private, mode 0600 journal,
the lifecycle fixture verified one generic stop followed by the applicable
reason for explicit local stop, viewer disconnection, the greeter request,
display blanking and sleep. Framebuffer resizing produced only the generic
stop. Preapproval input and denial produced no journal records, and all
recorded events used the fixed component with zero PID and numeric detail.

The archive matched the source patch, input hashes, native and headless
compositor logs, and the rebuilt diagnostics command. It is
`~/.local/state/vinix/section18-share-stop.0Y3L44.tar.gz` with SHA-256
`cbb9f0d1d61bf8fea3a3727903e1b81e3bdf7c8d53047e883f36d1b8c3876e33`.

### Transfer expiry qualification

Revision `715238086` passed 22 native RFB transport cases, 21 heap-tracked
journal cases and four event compatibility cases. The transport fixture
checked exact deadlines, viewer and file socket closure at a deadline, and
expiry of a received file before a late save. The diagnostics CLI listed
all four expiry kinds.

All 12 stock headless compositor cases passed. The expiry case checked one
record per approved transfer, continued view-only sharing, and owner-only
journal access. Local text, file paths and contents stayed private, and the
aggregate export contained only event counts.

The ordinary-account transport fixtures passed on AArch64 HVF and x86-64
TCG using the retained handshake kernels. The corrected x86-64 runner
prints the expiry marker from the parent after checking the ordinary
account's exit status.

The archive matched the source patch, native tests, compositor logs, input
pins and guest workspaces. It is
`~/.local/state/vinix/section18-screen-share-transfer-expiry.0aeMjm.tar.gz`
with SHA-256 `7b893d42fed26e0f49dec782a25407c8e304aaaef48bdcad131c08cb40ba8f6e`.

### Viewer audio upload expiry qualification

Revision `5bfe76a89` passed 22 native transport cases normally and with
AddressSanitizer and UndefinedBehaviorSanitizer. The tests checked both
waiting and incomplete audio uploads at the deadline, including closure
and release of the incomplete body. Closed peers, consent revocation, and
the separate playback and reply deadline left the audio expiry count unchanged.
The 21 heap-tracked journal cases and four compatibility cases passed, and
`vinix-diagnostics kinds` listed the new event.

The AArch64 and x86-64 QEMU transport fixtures verified that the incomplete
upload closed at its deadline while the viewer share stayed active. The
successful replays accepted the partial audio upload before queuing clipboard
text. This preserved the existing clipboard expiry check by keeping the
pending clipboard packet off the wire until its deadline.

All 12 headless compositor cases passed. They checked one audio expiry per
grant, the private journal mode, fixed fields, and count-only export. The
event omitted the socket path and audio bytes.

The source patch, native and compositor logs, input pins, and guest
workspaces matched `~/.local/state/vinix/section18-audio-expiry.d8fzDn.tar.gz`.
The archive SHA-256 is `30b801e662aeb7863622f45ccb284d14f2bb0d82926fab46adf2a2bca7ee1651`.

### Local control return qualification

Revision `a37e3a38a` passed all 22 native RFB transport cases in standard
and AddressSanitizer/UndefinedBehaviorSanitizer builds. The packaged
transport fixture passed in AArch64 HVF and x86-64 TCG using the pinned
kernels from the viewer audio upload expiry qualification. Both guests
checked the control-revoked state, ignored later viewer input, and cleared
the state for a new view-only approval.

All 12 headless compositor cases passed. The viewer's click at the taskbar
badge could only move the pointer. A local keyboard event cleared queued
viewer input and the held button before the local badge click opened the
panel. It reported returned control alongside a pending audio grant and
refused a stale control command. The same RFB connection delivered another
frame, and the private journal recorded exactly one control revocation. The
new status fit the panel in all six locales at both display scales.

The archive matched the complete retained workspace, including the source
patch, native logs, kernel pins and both guest workspaces. It is
`~/.local/state/vinix/section18-share-control-return.wkJZ92.tar.gz` with SHA-256
`d7d3c169f6061e6738ba4438379f40bc63bf0e1b4646608a7a3e049d88b24f9c`.

### Pending viewer disconnect qualification

Revision `e57dc073f` wakes the compositor for a readable pending viewer.
The compositor peeks at the socket during the pending state and immediately
before accepting a local approval. A quiet viewer can wait for approval up
to the consent deadline. EOF or early viewer data ends the invitation.

All 24 native transport cases passed in standard and sanitizer builds. The
two new readiness and stale-approval regressions failed against the prior
transport. Both pinned QEMU architectures verified a write-half shutdown
waking the consent poll, a departed viewer with queued input, and a fresh
invitation that delivered RFB only after local approval.

All 12 headless compositor cases passed. They checked that a departed
viewer's approval panel closed, that a stale control click left sharing
stopped, and that the session journal began recording only after a fresh
viewer was approved.

The archive matched the complete retained workspace, including the source
patch, host logs, kernel pins and both guest workspaces. It is
`~/.local/state/vinix/section18-pending-share.8XCp2C.tar.gz` with SHA-256
`3bd1a1a9d49a78c5460102e0c770c4b5ec8a2ad169e4ac4d469912a60310025c`.

### Framebuffer resize stop qualification

Revision `0d2c7906d` passed all 24 native transport cases in standard and
AddressSanitizer/UndefinedBehaviorSanitizer builds. Restoring the previous
transport check reproduced the missing resize reason. The current native
fixture verified an unapproved resize stayed silent, an approved resize
closed the viewer and supplied one reason, and a fresh viewer initialized
with the new dimensions. A frame with an invalid stride and different
dimensions generated only the generic stop.

The AArch64 HVF and x86-64 TCG transport fixtures passed with the pinned
kernels. Both guests exercised the height-change stop, viewer EOF and a
fresh local approval. All 12 headless compositor cases passed. The journal
fixture verified one resize event following the generic stop record,
silence before approval, and a private journal with fixed component and
zero PID and value fields. All 33 native journal cases passed, including
the legacy event ordinal check. All 24 store cases also passed with heap
tracking enabled. `vinix-diagnostics kinds` listed the new event.

The input companion suite passed when replayed with RAM-backed staging
after its first link attempt ran out of host disk space. The tests used
headless compositor fixtures and QEMU transport fixtures. Physical display
qualification remains open.

The compact verified evidence contains the source and kernel pins, host
test logs, guest serial and QMP traces, and the complete guest inventory.
It is `~/.local/state/vinix/section18-screen-share-resize.0d2c7906d.tar.gz`
with SHA-256 `36247273c52df87908310d22a85ebc02d9763a14f05d6c4a982974fdaf9665f0`.
The complete guest archive is
`~/.local/state/vinix/section18-screen-share-resize-full.W0720K/guest-workspaces.tar.gz`
with SHA-256 `c40613ed870a39b55ac4814397f0668dd043e00534dd43f6031d1e1f4cd78d8a`.
The durable copy passed a complete comparison against the retained workspaces.

### Approved connection timeout qualification

Revision `d2f38acaa` passed all 24 native transport checks in standard and
AddressSanitizer/UndefinedBehaviorSanitizer builds. Replaying the previous
transport code reproduced both missing timeout reasons. The current checks
verified that a successful write renews the stall deadline and that a
confirmed peer closure keeps its disconnect reason at either deadline.

The pinned AArch64 HVF and x86-64 TCG guests passed in 7.7 and 53.2 seconds.
Both filled the Unix socket with a pending framebuffer update and verified
one write-stall reason. They also checked a partial handshake through its
deadline and recovery with fresh local consent. All 12 native headless
compositor cases passed. The journal fixture verified exact event order,
silence for expired invitations and consent requests, and fixed timeout
events with zero PID and value fields in the private journal. All 36 native
journal cases and all 26 heap-tracked store cases passed. The diagnostics
CLI listed both new event names.

Both durable archives passed complete comparisons against their retained
workspaces. They are in
`~/.local/state/vinix/section18-screen-share-timeouts.rOzHJC`.

| Archive | SHA-256 |
| --- | --- |
| `qualification.tar.gz` | `22758dd9bf8428191386b01b543395f39a2f3cd0f247688b63283eb848781e28` |
| `guest-workspaces.tar.gz` | `638bff7c9e87e95cd054bb87d0463158a1d66c2d512959ae6e54fa70dfbe0772` |

### Approved protocol rejection qualification

Revision `205371189` passed all 25 native transport cases in standard and
AddressSanitizer/UndefinedBehaviorSanitizer builds. The new check covers
incompatible RFB negotiation and an unsupported indexed color format after
a complete handshake. Replaying the previous server reproduced the missing
rejection reason. All 36 journal cases and 26 heap-tracked cases passed.
The diagnostics CLI lists `screen_share_protocol_rejected`.

All 12 headless compositor cases passed. The diagnostics fixture verified
that early traffic created no record and that the approved rejection added
one event after the generic stop, with zero PID and value and no viewer
protocol bytes. It also checked the distinct disconnect, timeout, stall,
resize and local stop reasons. The AArch64 HVF and x86-64 TCG transport
guests confirmed the one-shot rejection and closure in 7.3 and 62.8 seconds.

The durable archives at `~/.local/state/vinix/section18-sharing-protocol.RQdycs`
passed complete byte and metadata checks against their source workspaces.

| Archive | SHA-256 |
| --- | --- |
| `qualification.tar.gz` | `b1a99a04f9583aea1de55bf878bd7fbeab9114b79f361a824fee6384cc779def` |
| `guest-workspaces.tar.gz` | `ee72d369f46f4362ac67c07c321cff88f9fee14a752862bf982285dd2d8d7d89` |

### Approved desktop teardown qualification

Revision `f6eb8a2ce` passed 25 native transport cases in standard and
AddressSanitizer and UndefinedBehaviorSanitizer builds, 36 journal cases,
and 26 heap-tracked journal cases. The diagnostics command listed both
new event names.

All five headless suites passed with RAM-backed staging. The compositor
kept an approved share active when a client vetoed reload. It closed the
viewer on accepted reload, exclusive display handoff, and a main-loop exit
with an exclusive app still queued. Each stop produced one cause event
after the generic stop. An unapproved invitation ended without a record.
The private file used mode `0600`, and the records omitted the executable
path and app title. The headless handoff stopped at the compositor helper
that returns the command to the main loop.

The AArch64 HVF and x86-64 TCG transport guests passed in 7.8 and 65.1
seconds. Both verified socket closure, one-shot attribution after
approval, and no attribution before consent.

The durable archive at
`~/.local/state/vinix/section18-share-teardown.hx1CUQ/share-teardown-proof.tar.gz`
passed complete byte and metadata checks against the source workspace.
Its SHA-256 is
`2e35c36f8b4bf184842d7df528153948d0981895196ac6c92ee917033580d177`.

### Remote control expiry qualification

Revision `c7d579700` passed all 27 native transport cases with manual
allocation and again with AddressSanitizer and UndefinedBehaviorSanitizer.
The deadline test accepted input one millisecond before expiry, cleared
queued input at expiry, and preserved the same viewer socket for video.
A fresh local approval received its own five-minute window. Simultaneous
viewer EOF retained its ordinary stop reason.

All 12 headless compositor, clipboard, and input cases passed. The
compositor cleared held pointer buttons and modifiers, delivered an
additional frame over the same socket, and recorded one fixed-field expiry
after revocation. The consent label passed glyph and width checks in six
languages. All 38 journal cases and 28 heap-tracked journal cases passed.
The native diagnostics command listed the new event once.

Both guest transports passed using the pinned `14021c7db` kernels, in
7.1 seconds on AArch64 HVF and 61.1 seconds on x86-64 TCG. The guests
verified that ordinary-account control expired on the deadline and the
approved viewer continued receiving video. The native replay used a
shorter RAM-backed socket path after the initial path exceeded the host
Unix socket limit.

The complete guest workspaces, native logs, and source patch matched the
durable archive at
`~/.local/state/vinix/section18-share-control-expiry.5NYHwe/control-expiry.tar.gz`.
Its SHA-256 is
`7d8fb3038ac0ad61c110f0e16fa2d672134ce46221d69bfeb10731f451e95575`.

### Timed viewing qualification

Revision `76b913ea7` passed all 29 native transport cases with manual
allocation and under AddressSanitizer and UndefinedBehaviorSanitizer.
A timed view delivered a frame one millisecond before expiry, ignored
viewer input, cleared pending clipboard and file data, and closed at the
deadline. An already observable viewer EOF kept its disconnect reason.

All 12 headless compositor, clipboard and input cases passed. They verified
the consent choices, the timed status and glyph coverage in six languages.
The fixture submitted the save dialog for a fully received upload at the
expiry boundary ahead of the next compositor tick. The picker closed, no file
was created, and the private journal recorded one fixed-field expiry for
that share. All 38 journal cases and 28 heap-tracked store cases passed.
The native diagnostics command listed the new event once.

With the pinned `14021c7db` kernels, the guest transport passed on AArch64
HVF in 6.2 seconds and x86-64 TCG in 25.7 seconds. Both ordinary-account
viewers received the final pre-deadline frame and observed EOF on the RFB,
file upload and audio sockets. The pending clipboard reply reached neither
viewer.

The source patch, native logs, pinned kernels and full guest workspaces
matched the archived evidence at
`~/.local/state/vinix/section18-share-timed-view.QsoA45/timed-view.tar.gz`.
Its SHA-256 is
`2b4f7ec0a143d693080eda9e002f921e58898f97e029fd18472a2a71096073be`.

### Sharing deadline display qualification

Revision `94a24d628` passed all 29 native transport cases in standard and
AddressSanitizer and UndefinedBehaviorSanitizer builds. Ordinary-account
transport guests on AArch64 HVF and x86-64 TCG matched the countdown to both
server deadlines, including the last millisecond and the deadline itself.
The full transport suites passed in 6.0 and 27.1 seconds.

The three headless compositor suites passed. They checked that the badge
showed the control countdown without opening the panel, that local takeover
cleared it, and that timed viewing displayed the remaining time in the
panel. Unlimited and closed-panel viewing showed no countdown. A second
boundary invalidated the display, while repeated checks within the same
second left it intact. Both labels fit at two display scales in all six
languages. The heap replay retained zero bytes from 100 badge and 100 panel
frames. The production AArch64 compositor built as a static executable.

The complete evidence archive matched its source, host logs, pinned kernels,
ordinary-account QEMU workspaces and the production AArch64 binary. It is
`~/.local/state/vinix/section18-share-deadline.eNkE7w/sharing-deadline.tar.gz`
with SHA-256 `def056221993df9af4c4e652f22a3118be6b7d03ee315a40671d4ea398c9cad8`.

### Invitation countdown qualification

Revision `62e645c90` passed all 30 native transport cases in standard and
AddressSanitizer and UndefinedBehaviorSanitizer builds. Ordinary-account
QEMU transport suites passed on AArch64 HVF in 6.0 seconds and x86-64 TCG in
25.6 seconds. An invitation expired at its original deadline, and a viewer
arriving at the last millisecond got a full 30-second approval window. A
viewer still waiting at that deadline disconnected before any RFB handshake.

All 12 headless compositor, clipboard and input cases passed. They verified
second-boundary redraws, expiry of both prompts, reopening on viewer arrival,
and the ordinary idle wait while the panel was closed. The approval prompt
kept the account confirmation and all local approval choices. Both new labels
fit at 1x and 2x in all six supported languages. The heap replay retained
zero bytes from 100 frames per timer. The production AArch64 compositor
built as a static executable.

The archive matched the retained source patch, native logs, pinned kernels,
both complete guest workspaces and the production AArch64 binary.
`~/.local/state/vinix/section18-invitation-countdown.6L23se/invitation-countdown.tar.gz`
has SHA-256 `334dc4b882a4bba33f8cb13de72124b5ee43f5c8b5b32e384fca9f0665bba68a`.

### Video pause qualification

Revision `33e36fd37` passed all 33 native RFB transport cases in standard and
AddressSanitizer and UndefinedBehaviorSanitizer builds. Native tests dropped a
wholly unsent framebuffer update, retained the viewer's request, and checked
that an active control grant cannot be paused. The resize check still ended a
paused share.

Ordinary-account QEMU transport passed on AArch64 HVF in 6.1 seconds and
x86-64 TCG in 24.8 seconds. Both guests saw no new pixels while paused,
completed a separately approved clipboard send, and received the current
frame on local resume. The pause preserved the original timed deadline. In
the backpressure case, the viewer received the frame prefix written before
pause, then EOF.

All 12 headless compositor, clipboard and input cases passed. The paused
badge, button labels, and timer fit at 1x and 2x in all six supported
languages. The compositor required the local panel to resume and retained
zero bytes over 100 frames with the paused timer visible. These runs cover
local compositor actions and guest transport separately.

The source patch, native logs, pinned kernels and complete guest workspaces
are in `~/.local/state/vinix/section18-share-video-pause.OA9uOG/video-pause.tar.gz`.
Byte and metadata verification passed. Its SHA-256 is
`98a15e9f65a04b1c02b297e8417fe79d6b77314177a90fe766f249a2f2aedbee`.

### Video pause journal qualification

Revision `6d83ae33b` passed 38 native journal tests, including 10 cases
under AddressSanitizer and UndefinedBehaviorSanitizer. The native
`vinix-diagnostics kinds` command listed both video event names.

All 12 headless sharing, clipboard and input cases passed. The compositor
checked the exact event order and count-only JSON, including one record per
successful local transition. Preapproval, duplicate, control-grant and
stale actions left the transition counts unchanged. Session lock and timed
expiry recorded their stop reasons. A pause during a partially written
frame recorded a local stop. The heap replay also passed the compositor's
100-frame retention checks. The unchanged RFB transport uses the prior
AArch64 and x86-64 QEMU qualification.
[Video pause qualification](#video-pause-qualification)

The source patch, native and headless logs, and the prior transport pins
are in
`~/.local/state/vinix/section18-video-pause-journal.hQtskJ/video-pause-journal.tar.gz`.
Complete byte and metadata comparison passed. The archive SHA-256 is
`56f75fef48d729ccf03e9aa2d07931f8bdebc6f501fc654053c5230c1e02a53e`.

### Active viewing limit qualification

Revision `49066b5f7` passed three native test files, two files with
AddressSanitizer and UndefinedBehaviorSanitizer and all 12 headless sharing
cases. Tests covered refusal during consent or remote control, an observed
peer disconnect, and preservation of a paused view and independently
approved clipboard send. The new label fit at 1x and 2x in all six languages.
Rendering 100 countdown frames retained zero heap bytes.

The ordinary-account RFB transport passed on AArch64 HVF in 6.2 seconds and
x86-64 TCG in 27.0 seconds with kernel revision `14021c7db`. Both guests
imposed a deadline on the existing connection, refused a second limit, sent
a frame one millisecond before expiry and closed the viewer and pending
transfers at expiry.

The AArch64 graphical replay used packaged OpenSSH and the retained kernel
from `c69c7fb04`. The final run selected untimed consent, then clicked the
control in the active panel. All 307,200 sampled viewer pixels matched the
local desktop before and after the click on the same RFB connection. The
owner-only journal recorded one limit decision. Lock produced viewer EOF
while SSH stayed connected. The same desktop passed the existing `--pause`
fixture. The host and guests ran on one physical machine.

The archive includes the source patch, test logs, exact executables and
graphical captures. It contains disposable SSH public keys and excludes
private keys and key-bearing boot images. The archive and a fresh restore
matched the complete byte and metadata inventory. Its path is
`~/.local/state/vinix/section18-active-view-limit.Fq6MPe/active-view-limit.tar.gz`.
The archive SHA-256 is
`59a5977b90757356cbbb8f423215266558bac88410eab813b06275c8a95a9c3c`.

### Bulk transfer cancellation qualification

Revision `ee5c47530` passed three native test files, two files with
AddressSanitizer and UndefinedBehaviorSanitizer, and all 13 headless
compositor checks from the committed source. The compositor verified the
six translated labels, the local panel gate, and one private cancellation
event across repeated clicks. Native socket checks covered a partly
written clipboard packet, a disconnected viewer, and preservation of a
paused view and a completed file status.

The full screen-sharing transport suite passed on AArch64 HVF in 6.3
seconds and x86-64 TCG in 32.3 seconds with pinned kernels from
`14021c7db`. Both guests revoked the clipboard send and receive, a file
download, an upload, and an audio transfer together. The three transfer
sockets closed, a late clipboard reply was ignored, and the timed viewer
received another frame on the same connection with its deadline unchanged.
The x86-64 replay used RAM-backed APFS for the sparse boot template.

The source patch, native logs, guest workspaces, and kernel pins are in
`~/.local/state/vinix/section18-screen-share-cancel-all.HCvcg3/cancel-all-transfers.tar.gz`.
The archive and a fresh restoration matched the complete byte and metadata
inventory. Archive SHA-256 is
`dde19563025a91eb49ad1ab4c518aba961f418f490a8edaa40747e5a16577728`.

### File transfer picker privacy qualification

Revision `346eb5121` passed 37 native transport cases, the same suite with
AddressSanitizer and UndefinedBehaviorSanitizer, and all 14 headless
compositor cases. A real RFB peer received no new video while the offer
picker was open or after a cursor-only or partial repaint when it closed.
The first complete redraw satisfied the pending viewer request with clean
pixels. A separate case required manual resume even after that redraw.
The receive picker also kept the canvas private through a successful save.

The full guest transport suite passed on AArch64 HVF in 6.3 seconds and
x86-64 TCG in 37.7 seconds with kernels pinned to `14021c7db`. Each guest
checked that the same RFB connection received the first public frame and
preserved its timed viewing grant and manual pause state.

The source patch, native logs, guest workspaces and kernel pins are in
`~/.local/state/vinix/section18-share-picker-privacy.H5fAWI/picker-privacy.tar.gz`.
The archive and a fresh restoration matched all 48 inventory entries. Its
SHA-256 is `f7690e0467c3dd6e70e9f386bb4929f5a5b289d249b9791121174e496dbf568d`.

Revision `0bb4c5304` kept public window thumbnails intact while the picker
was open and discarded private glass backdrops before the first complete
picker-free redraw. All 11 headless screen-sharing clipboard cases and all
11 glass cases passed. The broader taskbar suite reported the same center
pixel mismatch with the change, at `1cd252e4e`, and at the turn baseline
`043d9a6c9`.

The follow-up source patch, headless logs and both baseline replays are in
`~/.local/state/vinix/section18-share-picker-cache.8C0TOz/picker-cache-all-baselines.tar.gz`.
The archive and a fresh restoration matched all 11 inventory entries. Its
SHA-256 is `3b09ab1b2127e3c68a96cc5771bbf592f916e3663fcc94d4d1c43d6108bf93fc`.

### Application file picker privacy qualification

Revision `f35df8267` passed all 26 headless compositor cases and all 37
native transport cases. The native transport suite also passed with
AddressSanitizer and UndefinedBehaviorSanitizer. In the new compositor
case, a local RFB peer lost input control when the application opened a
system file chooser. It received no new pixels while the chooser was open,
when a Save chooser replaced it, or during the partial redraw after
cancellation. The first complete redraw delivered the expected clean
pixels. With manual pause active, the peer received those pixels after the
user explicitly resumed sharing.

The guest transport suite passed on AArch64 HVF in 6.1 seconds and x86-64
TCG in 30.8 seconds with kernels pinned to `14021c7db`. The application
chooser itself was exercised in the native compositor with a local RFB
peer.

The source patch, native logs, guest workspaces, and kernel pins are in
`~/.local/state/vinix/section18-app-picker-privacy.gTT8Av/app-picker-privacy.tar.gz`.
The archive and a fresh restoration matched all 49 inventory entries.
Its SHA-256 is `920b4574f2acb242866e11a59d099eb1403238dce12daa3c8eb5b5caea7d4192`.

### Five-minute viewing limit qualification

Revision `222f19e88` passed 38 host transport cases and 15 headless compositor
cases on macOS. The compositor exercised the local tray action against a
real RFB peer and checked the `5:00` countdown, preserved pause, and one
count-only journal entry for shortening the grant. The labels fit at both
tested scales in all six desktop languages.

The native guest suite passed on AArch64 HVF in 6.5 seconds and x86-64 TCG
in 27.9 seconds. Both guests shortened the active 15-minute grant, verified
that a repeat action could not move the deadline later, and received a
frame on the same connection one millisecond before expiry. At expiry the
viewer closed and the pending clipboard, audio and upload transfers were
revoked. The fixture advances the monotonic timestamps to exercise the
deadline.

The source patch, logs, kernel pins and guest workspaces are in
`~/.local/state/vinix/section18-five-minute-screen-sharing-222f19e88.tar.gz`.
A fresh restoration matched all 40 file checksums. The archive SHA-256 is
`57074ce1e6052f972db57350b03771a2738a6ddb4d4292524dd786987208c06e`.

### Viewer audio playback failure qualification

Revision `8013807c4` passed all 38 macOS transport cases in standard and
AddressSanitizer/UndefinedBehaviorSanitizer builds. The cases distinguished
an unsuccessful worker exit from malformed requests, a busy listener, and
an abandoned or expired upload. All 33 heap-tracked journal cases and 10
event compatibility cases passed. `vinix-diagnostics kinds` listed the
playback failure event.

All 15 headless compositor cases passed. A locally approved clip reached a
real worker on macOS, where Vinix audio output is unavailable. The worker's
failure left the RFB viewer connected and created one fixed-field record in
the mode-0600 session journal. The journal omitted the test PCM and socket
path, and the export contained only the event count. Display blanking revoked
a second clip during playback without adding another playback failure.

The source commit, commands, input pins, and complete host logs are in
`~/.local/state/vinix/section18-audio-playback-failure.8013807c4/qualification.tar.gz`.
The complete archive and its fresh restoration matched their inventories.
The archive SHA-256 is
`0e70daf13202ae63a94f55e9fa7c281bcd4401fa13dfa18f1f8f30dd1564701e`.

#### Graphical OpenSSH playback failure

Fixture revision `8ed53c019` passed on December 3, 2026, in AArch64 QEMU
HVF with VirtIO sound and x86-64 QEMU TCG with Intel HDA. Both guests used
packaged OpenSSH 9.9p2 and a compositor built from `2618a06c5`. The host
RFB client and curl used separate authenticated SSH forwards to the
ordinary graphical session. The guest kept its OSS device busy and
verified that a second file description received `EBUSY` on format
negotiation.

In each guest a local desktop action approved a valid PCM clip. Curl
received EOF without HTTP success and a replay required fresh consent.
The owner-only journal recorded one playback failure with fixed fields
and zero numeric detail. It contained zero playback completions. The
same RFB connection delivered 47,800 changed pixels that matched the
local desktop after the failure. Local lock closed the RFB connection
and returned to the greeter while the SSH tunnel stayed connected. An
AArch64 regression with the pinned playback-completion desktop played
all 12,000 approved frames and checked that local lock interrupted a
second clip.

The run logs, captures, binaries and input pins are in
`~/.local/state/vinix/section18-graphical-audio-failure.8ed53c019/graphical-audio-failure.zdelta`.
Its SHA-256 is
`03a91c752f8cb760aad11a49dcce6222559018332c97dfdfa93bd2f064faca81`.
The adjacent `RESTORE.txt` pins the graphical video-pause tar used as the
Zstandard delta base. Decoding the durable copy reproduced the complete
original archive byte-for-byte, and a fresh restoration matched the typed
inventory.

### Graphical OpenSSH clipboard qualification

Fixture revision `ca6c68e43` passed on AArch64 QEMU HVF and x86-64 QEMU TCG.
Both guests used packaged OpenSSH 9.9p2 and the retained compositor built
from `2618a06c5`. The host RFB client used a pinned SSH forward into the
ordinary desktop account. The sharing panel stayed unchanged when the
viewer sent unsolicited text. A local click approved one request and a
separate local click copied the delivered text. A second local approval
was canceled before delivery, and its late response left the panel unchanged.

The Start search field rendered the same pixels for local paste and an
independent keyboard entry of the approved value. The reference's final
keystroke used a distinct suffix to rule out a match against a partially
painted query. After cancellation, all 307,200 pixels in the same viewer's
frame matched the local desktop on each architecture. Local lock closed
the viewer, retired the active seat and returned to the greeter while the
SSH tunnel remained connected.

The owner-only journal contained exactly two receive approvals, one copy,
one receive cancellation and one lock stop. It recorded fixed fields with
zero numeric detail. All 38 native RFB transport cases passed with their
existing socket-root override pointed at RAM scratch.
[Graphical clipboard fixture](../tests/remote-screen-sharing/ssh/README.md#one-shot-incoming-clipboard)

The complete evidence is in
`~/.local/state/vinix/section18-graphical-clipboard.ca6c68e43/graphical-clipboard.zdelta`.
Its SHA-256 is
`9764c40927408d6ae488057e3f2ff161b289ecb3e796848eb52ed261ab21b3b7`.
The adjacent `RESTORE.txt` pins and decodes the retained playback failure
archive used as the Zstandard delta base. A fresh restoration from durable
storage matched the entire original tar and its complete typed inventory.

### Graphical OpenSSH outgoing clipboard qualification

Fixture revision `7e90deac1` passed on AArch64 QEMU HVF and x86-64 QEMU TCG
with packaged OpenSSH 9.9p2 and the retained `2618a06c5` compositor. The
ordinary user entered a number into the native Calculator with the local
keyboard and copied its display. The outside viewer received no clipboard
data before the local **Send clipboard text** action. The action announced
one value, and the viewer decoded the exact Calculator text after its
request. A replay produced no bytes. The local user canceled a second send
after its announcement, and the subsequent request also produced no bytes.

The next frame on the same connection matched all 307,200 pixels of the
local desktop on each architecture. Local lock closed the viewer, retired
the active seat and returned to the greeter while the SSH tunnel stayed
connected. The owner-only journal recorded exactly two approvals, one send
completion, one cancellation and one lock stop with fixed fields and zero
numeric detail. The existing incoming clipboard replay passed on AArch64,
and all 38 native RFB transport cases passed.
[Graphical clipboard send fixture](../tests/remote-screen-sharing/ssh/README.md#one-shot-outgoing-clipboard)

The complete evidence is in
`~/.local/state/vinix/section18-graphical-clipboard-send.7e90deac1/graphical-clipboard-send.zdelta`.
Its SHA-256 is
`c6e9b0f0e3b579f1736b99bcfe08717216556c78e7a0ba6c48808c096eff1979`.
The adjacent `RESTORE.txt` pins the graphical video-pause archive used as
the delta base. A fresh restoration from durable storage matched the
original tar byte-for-byte and its complete typed inventory.

### Graphical OpenSSH control takeback qualification

Fixture revision `c0d5849e4` passed on AArch64 QEMU HVF and x86-64 QEMU TCG
with packaged OpenSSH 9.9p2 and the retained `2618a06c5` compositor. The
ordinary desktop user clicked **Share with control (5 min)**. The outside
viewer typed `7` in Calculator after the local grant. The first local key
appended `5` and revoked control. The later remote `9` left the display at
`75`. Local Backspace returned the display to `7`. The checker compared the
display to independent references entered with the local QEMU keyboard.

The same viewer received a changed frame after takeback. All 307,200
pixels matched the local desktop on each architecture. Local lock closed
the viewer and retired the active seat while SSH stayed connected. The
private journal recorded exactly one control grant, one handshake, one
revocation and one stop attributed to the session switch. The journal
recorded zero numeric detail. All 38 native RFB transport cases and the
AArch64 outgoing clipboard regression passed.
[Graphical control takeback fixture](../tests/remote-screen-sharing/ssh/README.md#local-keyboard-takeback)

The complete evidence is in
`~/.local/state/vinix/section18-graphical-control-takeback.c0d5849e4/graphical-control-takeback.zdelta`.
Its SHA-256 is
`6d216dc63a784d56d534624d0d697e771291eb3521932c4d78646b6f6b725a9c`.
The adjacent `RESTORE.txt` pins the graphical video-pause archive used as
the delta base. A fresh restoration from durable storage matched the
original tar byte-for-byte and its complete typed inventory.

### Graphical OpenSSH outgoing file qualification

Fixture revision `42fdc3f20` passed on AArch64 QEMU HVF and x86-64 QEMU TCG
with packaged OpenSSH 9.9p2 and the retained `2618a06c5` compositor. An
ordinary desktop user selected a file in the local picker. The owner’s
pinned SSH client received zero bytes before opening the picker and again
after selecting the file, before confirming the offer. A second authenticated
UID was denied while the confirmed offer was active. The owner retrieved all
27 bytes of the selected binary fixture once with HTTP 200. A replay, a request
after the local user canceled a second offer, and a request after lock
all received zero bytes.

After cancellation the same RFB viewer matched all 307,200 local pixels
on both guests, including 46,332 changed pixels on AArch64 and 46,380 on
x86-64. Local lock retired the active seat, closed the viewer and returned
to the greeter while all three SSH tunnels stayed connected. The owner-only
journal recorded two approvals, one completion, one cancellation and one
stop attributed to the session switch. The transfer records used fixed fields
with zero numeric detail.

All 38 native RFB transport cases and all 15 headless compositor cases
passed. The AArch64 incoming-file regression passed on an isolated replay
after an RFB EOF timeout and a separate early read of the active-seat marker.
[Graphical outgoing file fixture](../tests/remote-screen-sharing/ssh/README.md#one-shot-outgoing-file)

The complete evidence is in
`~/.local/state/vinix/section18-graphical-file-send.42fdc3f20/graphical-file-send.zdelta`.
Its SHA-256 is
`99c2d6ac961ec3dd6a33d5dce246e928b2cf827d4af4cc712b2e71d64a008dc5`.
The adjacent `RESTORE.txt` pins the graphical video-pause archive used as
the delta base. A fresh restoration from durable storage matched the
original tar byte-for-byte and all 184 typed inventory entries.

### Graphical OpenSSH picker privacy qualification

Fixture revision `73661718d` passed on AArch64 QEMU HVF and x86-64 QEMU TCG
with packaged OpenSSH 9.9p2 and the pinned `2618a06c5` compositor. On each
guest, the outside viewer sent a full framebuffer request after the outgoing
picker painted. The request received zero bytes while the picker was visible
and again after 138,853 local picker pixels changed during selection.
Confirmation satisfied the original request with a frame that matched all
307,200 pixels of the picker-free desktop at the viewer's resolution.

The same runs verified the exact download, refusal before confirmation and
for a second UID, replay and cancellation refusal, continued video after
cancellation, and viewer EOF at local lock. All 38 native RFB cases and all
15 headless compositor cases passed.
[Graphical outgoing file fixture](../tests/remote-screen-sharing/ssh/README.md#one-shot-outgoing-file)

The full frames, host and guest logs, fixture binaries, and input pins are
in `~/.local/state/vinix/section18-graphical-picker-privacy.73661718d/graphical-picker-privacy.tar.gz`.
The archive SHA-256 is
`97fe807ef45afeb9fdf3342109acb27e3cf874e4292fc81aa9831c2cef5cfa06`.
A fresh restoration matched all 124 typed inventory entries and verified
the fixture binaries and received payloads.

### Graphical OpenSSH lock with an open picker qualification

Fixture revision `8e5d9337e` passed on AArch64 QEMU HVF and x86-64 QEMU TCG
with packaged OpenSSH 9.9p2 and the pinned `2618a06c5` compositor. After one
confirmed download and one confirmed offer cancelled locally, both guests
reopened the outgoing file picker and selected a file. The same RFB viewer
received zero bytes on a pending full-frame request before the local user
pressed Super+L. It then received EOF, the share and active seat retired,
and all three SSH tunnels remained connected. The outgoing SSH forward
returned zero download bytes before and after lock.

The guest inotify watch recorded each confirmed offer's socket creation and
zero creations while the third selection remained unconfirmed through lock.
The private journal contained the two earlier approvals, one completion,
one cancellation and the session-switch stop. Both guests also passed the
exact 307,200-pixel confirmation/resume comparison, and all 38 native
RFB cases and 15 headless compositor cases passed.

Earlier x86-64 replays differed at 22 and 23 pixels within the viewer's
taskbar clock seconds at x627–630 and y467–472. The final x86-64 fixture
hides seconds for its disposable desktop account. Earlier AArch64 replays
with seconds hidden reached the guest pass marker and timed out waiting
for host EOF. The successful AArch64 replay uses default clock preferences.
Both final replays keep the OpenSSH listener live through host assertions
and require actual EOF within the bounded receive window.
[Graphical outgoing file fixture](../tests/remote-screen-sharing/ssh/README.md#one-shot-outgoing-file)

The full frames, retry evidence, logs, fixture binaries and input pins are in
`~/.local/state/vinix/section18-graphical-picker-lock.8e5d9337e/graphical-picker-lock.tar.gz`.
The archive SHA-256 is
`d03877085f183e5c1706d5a4572229e5a4bd6bbc3982f70e42960cc2cc4238d1`.
A fresh restoration matched all 165 typed entries and reverified the fixture
binaries and received payloads.

### Graphical OpenSSH reinvitation qualification

Fixture revision `4fe6cea17` passed on AArch64 QEMU HVF and x86-64 QEMU TCG
with packaged OpenSSH 9.9p2 and the pinned `2618a06c5` compositor. The
fixture authenticated two separate host-key-pinned SSH connections as the
same desktop user. The second connection's forward reached EOF with zero
bytes while the approved viewer was active and again after that viewer
disconnected. The first viewer continued to receive frames after the
duplicate was refused. Disconnecting it retired the invitation and left
the same local desktop session active.

The local user created a new invitation. The replacement viewer received
zero bytes while local approval was pending, then received a frame after
the user approved it. On each guest all 307,200 pixels matched the local
desktop in the first viewer's frames before and after the refusal and in
the replacement viewer's first approved frame. Local lock closed the
replacement viewer while both SSH transports remained connected. The
owner-only journal recorded the handshake and disconnect sequence for the
first viewer and the handshake and session-switch stop for the second.
All 38 native RFB cases and the AArch64 graphical outgoing-file regression
also passed.
[Fresh invitation fixture](../tests/remote-screen-sharing/ssh/README.md#fresh-invitation-after-viewer-disconnect)

The full frames, logs, fixture binaries and input pins are in
`~/.local/state/vinix/section18-graphical-reinvite.4fe6cea17/graphical-reinvite.tar.gz`.
The archive SHA-256 is
`5aa3d7bcb60cfa711ff0e1cf36cb32086b19632c0199028d0a8f84c88f142953`.
A fresh restoration matched all 95 typed entries and reverified the
fixture binaries, frame pairs, both SSH refusals and all eight private
journal records on each architecture.

### Graphical OpenSSH clipboard during video pause qualification

Fixture revision `af2587bff` passed on AArch64 QEMU HVF and x86-64 QEMU TCG
with packaged OpenSSH 9.9p2 and the pinned `2618a06c5` compositor. The
ordinary desktop account kept one RFB viewer connected through pinned SSH.
With video paused and a full framebuffer request pending, a local Calculator
redraw changed 198,842 pixels. The viewer received zero bytes before local
clipboard approval and one exact Calculator value after approval and a
viewer request. Replay and hovering over **Resume video** yielded zero bytes.

Local resume answered the pending request, including 122,065 verified
changed pixels. The first frame matched all pixels outside the video
button's hover repaint. After closing the local sharing panel, the next
frame matched all 307,200 local pixels on both architectures. Local lock
closed the viewer while SSH stayed connected. The owner-only journal
recorded one clipboard approval and completion between pause and resume,
followed by the session-switch stop. All 38 native RFB cases passed in
standard and AddressSanitizer and UndefinedBehaviorSanitizer builds.
[Graphical clipboard pause fixture](../tests/remote-screen-sharing/ssh/README.md#outgoing-clipboard-during-video-pause)

The complete frame captures, logs, fixture binaries, source patch and
input pins are archived at
`~/.local/state/vinix/section18-graphical-pause-clipboard.0JM4KS/pause-clipboard.tar.gz`.
Its SHA-256 is
`17a5cf976b2e94915b2ee80f3ebc8db9315b946550b9a98b6678ce96f4211b12`.
A fresh restoration verified all 94 typed entries and all three fixture
binary checksums.

The same fixture revision passed the existing `--clipboard-send` workflow
on AArch64 QEMU HVF. Its restored 40-entry archive is at
`~/.local/state/vinix/section18-graphical-pause-clipboard.0JM4KS/clipboard-send-regression.tar.gz`,
with SHA-256 `ee4b9c42ced542ce7228c56654fca9eb285fe0502b1d49b2b58a1e81f7857c9c`.

### Graphical OpenSSH viewing expiry qualification

Fixture revision `009069ff0` passed on AArch64 QEMU HVF and x86-64 QEMU TCG.
Both guests ran packaged OpenSSH and the pinned `2618a06c5` compositor. The
desktop owner selected **End in 5 min** during an active view-only share.
Frames requested at 292.194 and 292.226 seconds matched all 307,200 local
pixels, respectively. The same viewers reached EOF at 300.064 and 300.032
seconds, before local lock. The original tunnels stayed connected and
refused a new viewer while the desktop seat remained active.

The owner-only journals independently measured 300.058 and 300.026 seconds
between the limit decision and `screen_share_view_expired`. They recorded
one stop followed by the expiry reason. The first x86-64 run reached viewer
EOF and timed out waiting for the guest witness. The successful replays
limited the guest's journal polling to the end of the countdown.

The AArch64 `--limit-view` regression and all 38 native RFB cases passed,
including AddressSanitizer and UndefinedBehaviorSanitizer runs.
[Graphical viewing limit fixture](../tests/remote-screen-sharing/ssh/README.md#viewing-limits-and-expiry)

The restored proof matched 140 entries and all six fixture executable
checksums. The archive contains frame captures, guest and host logs, the
first x86-64 attempt, the source patch, and pinned replay inputs. It is at
`~/.local/state/vinix/section18-graphical-view-expiry.MZ8ZrY/view-expiry.tar.gz`
with SHA-256 `1111dabf651dd0d4fb1c6b5b141771632e7376eb24ebadafb6a0ce5b74a40263`.
