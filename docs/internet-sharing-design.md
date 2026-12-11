# Internet sharing: design

Status: decided on 2026-12-12 (owner's answers: introduce only, pairing by short code, server address
in Settings, its own switch). Builds on LAN sharing (`docs/lan-sharing-design.md`); everything there
still holds.

## Goal

Paired devices can watch each other's library when they are not on the same network (a laptop at a
café, a friend's PC). A small server that the owner hosts, **kinora-connect**, only introduces the
devices to each other. The video goes straight from device to device; it never passes the server.

Out of scope: relaying traffic when a direct connection is impossible (the owner chose "introduce
only": some networks, for example two strict mobile networks, cannot connect, and Kinora says so),
IPv6 (IPv4 only for now), phones.

## User flow

1. **Settings → Sharing → Over the internet** (on both devices):
   - "Connect over the internet", off by default.
   - "Connection server", empty at first. The server prints the exact text to paste, as
     `connect.example.com:47823#<server fingerprint>`.
   - A status line: "Connected", "Connecting…", or what went wrong.
2. **Pair from far away**: on the device that shares (the PC), "Get a code" shows a code like
   `K7PQ-4XMC`, valid 10 minutes, once. On the other device (the laptop), type it under "Have a code?"
   and press Connect. From here it is the LAN pairing: both see the same 6-digit check code,
   "Codes match" on the laptop, Allow on the PC.
3. **Watch**: paired devices (paired at home or by code) reach each other wherever they are while
   both have "Connect over the internet" on. The home network is tried first; the internet is used
   when that fails. Nothing else changes: the merged library, playback through the relay, progress.

## How a connection is made

```
laptop                       kinora-connect (UDP 47823)                PC
  |── QUIC, own cert ──────────────►|◄────────────── QUIC, own cert ─────|  (both stay connected,
  |                                 |                                    |   keep-alive every 15 s)
  |── Dial {PC fingerprint|code} ──►|── Ring {laptop fp, laptop addr} ──►|
  |                                 |◄── Answer {accept} ────────────────|  PC: a paired device,
  |◄─ Meet {PC fp, PC addr, name} ──|                                    |  or its open code
  |                                 |      PC sends UDP "punch" packets to the laptop's address
  |── QUIC to PC's address (same UDP socket) ─────────────────────────────►|  hole punching
  |◄═══════ HTTP/1.1 per QUIC stream: the LAN protocol (pairing, library, files, progress) ═══════►|
```

- Each device has **one UDP socket** (one quinn endpoint) for the server and for peers, so the
  address the server sees is the one peers must use. The PC sends a few small UDP packets to the
  laptop's address to open its own router, then accepts the laptop's QUIC connection.
- The device **identity is the LAN identity**: the same self-signed certificate is the QUIC client
  certificate towards the server and the QUIC certificate between devices. The server knows a device
  only as the SHA-256 fingerprint of its certificate; a device cannot register as another.
- Between devices, QUIC's TLS 1.3 pins the other device's fingerprint exactly as LAN TLS does. Each
  request opens a QUIC stream and runs the existing HTTP/1.1 routes on it (`server::handle`).
- The device **pins the server** by the fingerprint after `#`. A wrong server cannot read anything
  anyway (everything between devices is end-to-end TLS), but pinning keeps strangers from learning
  which devices are online and from where.

## Security

- A device accepts a Ring only for a paired device's fingerprint, or for its own open code. Its
  address goes only to devices it accepted. It accepts QUIC connections only from addresses it
  accepted in the last 30 s; everything else is ignored without an answer.
- Codes: 8 characters from 32 (40 bits), valid 10 minutes, one use, one open code per device.
  The server allows 5 wrong codes per IP address per minute. A code only starts the LAN pairing: the
  6-digit check and Allow on the PC still decide, so a guessed code alone gets nothing.
- The server keeps nothing on disk but its own key, and nothing in memory but the open connections,
  open codes and Rings waiting for an answer (10 s).
- Limits on the server: message size 4 KiB, 16 connections per IP address (IPv6: per /64),
  2000 in all (`--max`), 60 dials and 5 wrong codes per IP address per minute (kept per address,
  so a device cannot reset them by connecting again).
- A device's QUIC endpoint lets a stranger open 4 streams at once from the handshake on (a limit
  lowered later would not take back streams already allowed); a paired device gets 48. Outgoing
  connections accept no streams from the other side.
- When dialling a paired device, only the address comes from the server: the connection is pinned
  to the fingerprint asked for.

## Parts

| Part | Job |
| --- | --- |
| `crates/kinora-connect` (new) | lib: the wire messages (`proto`); feature `server`: the server. bin: `kinora-connect`, one static binary. |
| `kinora-core/src/share/net.rs` (new) | The quinn endpoint, the session with the server (reconnects), dial by fingerprint or code, open code, accept Rings, punch, accept peer connections and hand them to the server. |
| `share/server.rs` | Serving split from the TCP accept loop so a QUIC connection is served too (same routes, limits, pools). |
| `share/client.rs` | A client reaches a device on the LAN address or through `Net`: the live QUIC connection first, else LAN, else dial. |
| `bridge/share.rs`, `SettingsPage.qml` | The switch, the server field, the status, Get a code, Have a code. |

Wire format with the server: one QUIC stream opened by the device, messages as a 2-byte big-endian
length then JSON (ALPN `kinora-connect/1`). Between devices: ALPN `kinora/1`.

## Server

- Rust, tokio (one thread) + quinn + rustls (ring). No database, no HTTP. One static binary
  (musl, about 2.2 MB). Measured: 2 MB of RAM idle, 23 MB with 500 devices connected (about 45 KB
  each, mostly QUIC and TLS state).
- `kinora-connect [--listen 0.0.0.0:47823] [--data DIR] [--host NAME] [--max N]`. On first start it
  makes its key in `DIR` (default `./kinora-connect-data`) and prints the text to paste into Kinora.
- Deploy: `packaging/connect/build.sh [x86_64|aarch64]` builds `dist/kinora-connect-<arch>` in a
  `rust:alpine` container; `packaging/connect/kinora-connect.service` is a hardened systemd unit
  (its journal shows the text to paste). Open UDP 47823.

## Errors shown

- No server set or switch off: internet sharing does nothing; the LAN works as before.
- Server unreachable: "Could not reach the connection server." (status line; retried with back-off).
- Server presents another key: "The connection server's identity changed. Paste its address again."
- Wrong or expired code: "That code is not valid. Ask for a new one."
- Device not connected to the server: as today, the device shows as "off".
- Hole punching fails: "Could not connect to <name> directly. Its network or this one blocks it."

## Testing

- Unit: proto round trip and size limit, code format, server rate limits.
- In-process end-to-end (`kinora-core/tests/net_e2e.rs`): a real kinora-connect on 127.0.0.1 and
  devices; pair by code, list the library and stream a byte range over QUIC, dial by fingerprint,
  home address that does not answer falls back to the internet, wrong and withdrawn codes, the
  wrong-code limit, a stranger refused, a server with another key refused, the stranger stream limit.
- Done once by hand (2026-12-12): two hidden app copies in a private network namespace paired by
  code through a local kinora-connect and showed each other online.
- Not testable here: real NATs. The owner must try two devices on different networks.
