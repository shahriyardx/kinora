# Architecture

Kinora is a Cargo workspace with one app and one library crate. The app is a thin Qt Quick shell; everything
that can be tested without a window lives in the library.

```
crates/kinora-core      logic, no UI, no Qt
crates/kinora           Qt app: QML interface, Rust objects it binds to, libmpv video item
helpers/torrent         Go program that turns a torrent into a local HTTP stream
packaging/              per-system build and installer scripts
```

## kinora-core

Plain structs and functions. Network calls are `async` (reqwest) and never hold `&mut` state across an `.await`:
they take clones and return results, and the owner (the Qt thread) applies them.

| Module | What it does |
| --- | --- |
| `library/` | `Library` (the saved collection, filing by name or folder type, metadata matching), `models` (titles, items, playlists; a title is a movie, a series or a plain video), `folders` (watched folders), `wishlist` |
| `metadata/` | `parser` (title, year, season and episode from a file name), `palette` (accent colour from a poster) |
| `services/` | `tmdb`, `opensubs` (online subtitles), `updater` (GitHub releases, self-install) |
| `streams/` | `m3u` (playlists), `torrent` (talks to the Go helper) |
| `playback/` | `keymap` (rebindable keys), `intros` (learned Skip Intro), `plugins` (mpv scripts) |
| `prefs`, `paths`, `util` | Settings, data and cache folders, small helpers |

Rule: `kinora-core` never imports Qt, and nothing in it knows about the window.

## kinora (the app)

```
src/main.rs          start-up: single instance, graphics setup, QML engine
src/bridge/          cxx-qt objects: one per screen area (player, library, streams, settings, ...)
  player.rs          the `Player` object; player/ holds its parts (mpv, queue, controls, system, intro)
  library.rs         the `Library` object; library/ holds its parts (import, edit, metadata, watching)
src/platform/        media keys, keep-awake, single instance, macOS data import
cpp/                 `MpvItem`: libmpv rendering into a Qt Quick item, and the timeline thumbnailer
qml/                 pages, components, theme
```

A bridge object owns a `kinora-core` store, calls it, and publishes the result to QML as properties and signals.
Long work (network, disk scans, mpv reads that can block) runs on a worker and returns to the Qt thread through
`CxxQtThread::queue`.

## LAN sharing

`kinora-core/src/share/` holds the Qt-free engine: device identity, pairing code, mutual-TLS HTTPS server and
client, mDNS discovery, the 127.0.0.1 relay mpv plays remote files through, library merging and the progress
outbox. The app side is `src/bridge/share.rs` (the `Share` object and the service on the tokio runtime),
the merged titles in `library.rs`, `kinora://<device>/<item>` targets in the player, and the tray
(`cpp/tray.cpp`) and start at login (`src/platform/autostart.rs`). Design: [lan-sharing-design.md](lan-sharing-design.md).
Its files are in `<data>/share/` (identity, `peers.json`, `settings.json`, `outbox.json`, and per paired device
its cached library and images under `peers/<id>/`).

Internet sharing ([internet-sharing-design.md](internet-sharing-design.md)) adds `share/net.rs`: one quinn
(QUIC) endpoint that talks to the connection server and to other devices, which reach the same routes over
QUIC streams (`Server::serve_quic`). The connection server is its own crate, `crates/kinora-connect` (wire
messages for the app, and the server binary).

## Where things are saved

| System | Data (`library.json`, `settings.json`, images, plugins) | Cache |
| --- | --- | --- |
| macOS | `~/Library/Application Support/Kinora/desktop` | `~/Library/Caches/Kinora` |
| Linux | `$XDG_DATA_HOME/kinora` | `$XDG_CACHE_HOME/kinora` |
| Windows | `%APPDATA%\Kinora` | `%LOCALAPPDATA%\Kinora\cache` |

`KINORA_DATA_DIR` overrides the data folder. On the first Mac launch the old SwiftUI app's files are copied in once.

## Releases

All platforms ship in one GitHub release with one version, set once in `[workspace.package]` in the root `Cargo.toml`.
