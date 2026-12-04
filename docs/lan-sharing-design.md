# LAN sharing: design

Status: design approved in conversation on 2026-12-05; this document is the reference for the implementation plan.

## Goal

Movies, series and videos on one computer (for example a PC) can be watched from another computer running Kinora
(for example a laptop) on the same home network, without copying the files. Both devices may share and watch.
Works the same on Linux, Windows and macOS (one Rust + Qt codebase).

Out of scope: the internet (only the local network), phones and TVs, streams/torrents/M3U playlists (only the
library: Movies, Series, Videos), transcoding (the watching device must be able to play the file as is).

## User flow

1. **Turn sharing on** (on the PC): Settings → Sharing → "Let my devices watch this library". Off by default.
   Also: "Name on the network" (default: the computer's name), "What to share" (Movies / Series / Videos),
   "Start Kinora in the background when I log in" (off by default), and the list of allowed devices.
2. **Find and connect** (on the laptop): Settings → Sharing → "Devices nearby" lists devices that share (name
   only). "Connect" opens a dialog with a 6-digit code: "Does <PC name> show this code?" with "Codes match"
   and Cancel, and "Waiting for the PC…" until the PC answers. The laptop confirms too (as Bluetooth numeric
   comparison): a device that only pretends to be the PC on the network cannot get the laptop to pair with it
   without the laptop's user seeing a code the real PC never showed.
3. **Allow** (on the PC): a dialog over whatever is open: "<Laptop> wants to watch your library", the same code,
   Deny / Allow. Only when both users accept ("Codes match" on the laptop, Allow on the PC) do both sides
   remember each other, until one removes the other. Cancel on the laptop closes the connection, which closes
   the PC's dialog (a Deny); Deny on the PC closes the laptop's dialog. If the PC allowed first and the laptop
   then cancels, the PC lists the laptop until it is removed there (the laptop does not remember the PC). The PC's "Allowed
   devices" list shows each device with what it is watching now and a Remove button.
4. **Watch, one library** (on the laptop): the PC's titles join Home, Movies, Series and Videos. A small
   "PC" label (device icon) marks titles whose files are all on another device; episodes on another device get
   the label on the title page. Chips filter by device ("All", "This laptop", "<PC name>"). The sidebar foot
   shows each paired device with a green dot (online) or "off".
5. **Play**: the video streams; nothing is copied. A pill "Streaming from <PC name>" shows in the player.
   If the PC becomes unreachable: "<PC name> is no longer reachable. Playback stopped at 48:12. Kinora keeps your
   place and resumes when the PC is back." with "Back to library" and "Try again".

Mockups: `kinora-lan-flow.png` (all screens) and `kinora-lan-options.png` (layout choice, option 1 chosen) were
made during the design; they are not in the repo.

## Architecture

New core module `crates/kinora-core/src/share/` (no Qt types, unit-tested):

| Part | Job |
| --- | --- |
| `identity` | Creates this device's key pair and self-signed certificate on first use (`share/identity.crt` and `share/identity.key`, the key readable by the user only; both written atomically). A pair that is incomplete or does not match is made again (logged); any other read error is shown ("Could not read this device's identity: …") rather than silently making a new identity. Exposes the certificate's SHA-256 fingerprint and a stable device ID. |
| `discovery` | mDNS / DNS-SD service `_kinora._tcp` (crate `mdns-sd`). Announces only while sharing is on: TXT = device ID, display name, protocol version. Browses for others while Settings → Sharing is open or paired devices are expected. |
| `server` | HTTPS (rustls, TLS 1.3, mutual TLS) on port 47821 by default, or a free port when that is taken (the port is published via mDNS). Endpoints below. The app implements `Host`; the library comes from `Host::snapshot() -> Arc<export::Snapshot>` (wire library, item ID → file, allowed image names), which the app builds with `Snapshot::new(titles, shared, images_dir)` only when the titles or the shared categories change, so no request rebuilds the library. The server calls it on a blocking thread and opens files with async I/O. |
| `pairing` | The pairing request, the code, and `share/peers.json` (paired devices: ID, name, certificate fingerprint, added date). |
| `client` | `Client::new(id, addr, pin)` talks to a paired device with its pinned certificate (required): library, images, files, progress. `Client::for_pairing(id, addr)` can only `pair(my_name, confirm)`, where `confirm(code)` is this user's answer. |
| `relay` | On the watching device: an HTTP server on `127.0.0.1`, random port, random 128-bit secret in the path, running only while a remote file plays. mpv opens `http://127.0.0.1:<port>/<secret>/<peer>/<item>`; the relay forwards GET with Range to the peer over the pinned TLS connection. |
| `merge` | Joins the local library with cached peer libraries (see below). Pure functions. |

App side (`crates/kinora`): a `Share` bridge (QObject singleton) for settings, discovery list, pairing dialogs,
peer status and "who is watching"; Settings → Sharing page; pairing dialogs; library/player changes; tray icon
and autostart.

### Server endpoints (all require a paired client certificate except `pair`)

- `POST /v1/pair/start` – pairing request `{name, commit}` (`commit` = hex SHA-256 of the client's random
  nonce); only while sharing is on. Answers `{nonce}` (the server's random 32-byte nonce).
- `POST /v1/pair/finish` – `{nonce}`: the client reveals its nonce; the server checks it against the commit and
  that the client certificate is the same, then asks the user (60 s timeout). Allow → `{id, name}`.
  A pending pairing with no finish within 60 s is dropped.
- `GET /v1/library?since=<version>` – titles of the shared categories, as library JSON without file paths
  (items carry opaque IDs). Returns 304-style "unchanged" when `since` is current.
- `GET /v1/image/<name>` – a poster/backdrop/still from the images folder (names only from the library JSON).
- `GET /v1/file/<item id>` – the video, with Range support (seeking). The server maps the ID to a path from its
  current library; IDs not in a shared category are 404.
- `GET /v1/file/<item id>/sub/<n>` – external subtitle files found next to the video.
- `POST /v1/progress` – `{item, position, duration, watched, at}`; last write by timestamp wins.

## Joining the libraries

- On connect, the laptop fetches the peer's library and caches it (`share/peers/<id>/library.json` and images),
  then polls `since=<version>` every 10 s while the peer is reachable. When it is not, the cached titles
  stay visible, greyed and not playable.
- Same TMDB ID (and kind) on both devices → one card. Series episodes are joined by season/episode. When an
  episode exists on both, the local copy plays. Titles without a TMDB match stay separate cards.
- The device label on a card means all of its files are on that device; episode rows carry their own label.
- Watch progress belongs to the device that has the file. The watcher sends position every 5 s while playing
  (as local saving does) and on stop; unsent updates are queued and sent when the peer is back. Continue Watching
  therefore matches on both devices.
- From the laptop, remote titles can be marked watched/unwatched (sent to the owner). Fix Match and Remove only
  work on the owning device; the laptop says "Change this on <PC name>".

## Background mode

- With sharing on, closing the window hides it and Kinora stays in the system tray (menu bar on macOS). Menu:
  Open Kinora, Sharing On/Off, "<device> is watching <title>" (while it is), Quit Kinora.
- With sharing off, closing quits as today. Without a tray (`QSystemTrayIcon::isSystemTrayAvailable()` false,
  e.g. GNOME without an extension), closing minimizes instead; launching Kinora again (single-instance hand-off)
  shows the window.
- `--background` starts without a window. "Start in the background when I log in" registers it: Linux
  `~/.config/autostart/kinora.desktop`, Windows `HKCU\…\Run`, macOS a login item.
- While a peer streams, the sharing device is kept awake (existing keep-awake); otherwise it may sleep and then
  shows as "off" on other devices.
- The tray needs Qt Widgets (`QApplication`, about 6 MB more per package).

## Security

- Every connection is mutual TLS 1.3 with self-signed device certificates. After pairing both sides pin the
  other's fingerprint; any other certificate is refused (except for `POST /v1/pair/start` and `/v1/pair/finish` while sharing is on).
- **Pairing code** (commit-then-reveal, as Bluetooth numeric comparison / ZRTP): the client sends a commitment
  to a random 32-byte nonce, the server answers with its own random nonce, then the client reveals its nonce.
  Code = 6 decimal digits of SHA-256 over `x|y|client nonce|server nonce` (x, y = both fingerprints sorted).
  Both devices compute it from the certificates they actually see; because each side fixes its nonce before it
  learns the other's, a device in the middle cannot search for certificates or nonces that give both screens
  the same code (it gets one guess in 1 000 000).
- Started pairings are kept per device (client certificate fingerprint), at most 8; when full, the oldest
  unfinished one is dropped. A device can finish only its own (the finish must come with the same
  certificate), so no one can block or clear another device's pairing. A start with no finish expires after
  15 s. A finish uses its pairing up; a wrong nonce clears only that device's own pairing. Only the dialog is
  single: a valid finish while a dialog is open gets 409; after finish the user has 60 s to answer. Requests
  while sharing is off are refused.
- 10 s cooldown after a Deny, per device (certificate fingerprint).
- At most 5 pairing starts per rolling 60 s per source (an IPv4 address or an IPv6 /64, as for connections
  below) and 10 per rolling 60 s from all sources together (429 beyond that). Every start counts, also one
  that is refused, expires or fails its commit. Why: each start gives a fresh server nonce, and a device in
  the middle learns the code of its own session with the sharer from a `start` alone (it can compute the
  code before it finishes, and never finishes when it does not match). The bound that matters: it must hit
  the code the watcher shows while the real user's single pairing attempt is open, and the watcher waits at
  most 70 s. In that time the global cap allows at most 20 starts (10 at once, then 10 more when the first
  leave the rolling minute), so per user attempt the success probability is at most 20 in 1 000 000 (2e-5),
  and the watcher's user must
  still press "Codes match" (and the sharer's user Allow). Accepted cost: someone on the same network can
  use up the global budget and so delay a real pairing by up to a minute at a time; they cannot get in, a
  dialog shows only after a valid finish, and turning sharing off stops it.
- Connection limits (nothing is keyed on an unpaired certificate, since one costs nothing to make):
  "strangers" are connections still in the TLS handshake or from an unpaired certificate. At most 4 per source
  (an IPv4 address; an IPv6 /64 prefix, since one device can hold many addresses in it; an IPv4-mapped IPv6
  address counts as its IPv4 address); over that a new connection is dropped at once. At most 16 strangers in
  all: when full, the oldest one that is not serving a request (still in the handshake, or unpaired and idle)
  is closed to admit the newcomer, so no one can hold the pool forever and a paired device that retries gets
  through. Only when all 16 are serving a request is the newcomer dropped. As soon as the handshake shows a
  paired certificate, the connection moves to its own pool of 48 and can no longer be evicted. TLS handshake,
  each request head and each request body: 10 s (a body that does not arrive in time gets 408 and the
  connection closes). A stream whose client takes no chunk for 30 s ends. Unpaired connections serve one request each (no keep-alive). Request bodies
  (pairing, progress): at most 64 KiB, else 413. Unpaired certificates reach only `/v1/pair/start` and
  `/v1/pair/finish`; everything else is 403 without reading the body.
- Remove deletes the peer from `peers.json` and closes its open connections at once.
- Only items of shared categories, by ID; no request carries a path; full paths are never sent.
- mDNS announces only name, device ID and protocol version. Library counts are shown only after pairing (the
  "24 movies · 6 series" line in the mockup moves to paired devices).
- The relay listens on 127.0.0.1 only, with a random secret, and only while playing.
- Firewalls: Windows asks on first listen (allow on private networks; the setup may add a private-profile rule).
  On Linux, when no devices are found, Settings shows a hint with the port to open.

## Errors

- Peer unreachable during playback → stop, keep position, dialog with Try again.
- Slow network → mpv buffering, "Buffering…" note.
- File gone on the owner → 404 → clear message; the title disappears at the next refresh.
- Pairing denied / wrong code / timeout → plain message on both sides, nothing saved.
- No devices found → hint: same network, sharing on, firewall.

## Testing

- Unit tests: pairing code, merge (duplicates, split seasons, local preferred), ID→path mapping refuses
  everything else, progress queue and last-write-wins, library `since` versions.
- In-process end-to-end test: two server/client instances on 127.0.0.1 with temporary data folders pair, list,
  fetch a byte range through the relay and post progress. No video plays and no window opens.
- Manual test on two real devices by the owner (the quickemu VM's user-mode network does not pass mDNS).

## Build order

1. Core: identity, pairing, server, client, relay, merge, with tests.
2. Settings → Sharing and the pairing dialogs.
3. Merged library, playback through the relay, shared progress.
4. Tray icon, background start, autostart.
5. Release.
