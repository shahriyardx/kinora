# Kinora: rename + Linux/Windows desktop app

Date: 2026-12-01
Status: design approved in chat, awaiting written-spec review

## Goal

1. Rename the Mac app from **Lumen** to **Kinora** ("Lumen" is already used by several video apps).
2. Ship Kinora for **Linux and Windows** with the same features as the Mac app, a modern minimal UI, and good video playback on Wayland (the main dev machine runs Hyprland).

Success means: on Linux and Windows a user can install Kinora, add folders, get a TMDB-matched library, play anything mpv can play, stream links, playlists and torrents, and use every feature the Mac app has today (v0.2.0), with the "Ambient" look described below.

## Decisions (made in chat)

| Topic | Decision | Why |
|---|---|---|
| Name | Kinora, on all three systems | Simple, easy to remember, "kino" = cinema |
| Desktop stack | Rust + Qt Quick (QML) via `cxx-qt`, libmpv for playback | User wants Rust; Tauri can't embed mpv well on Wayland |
| Location | Same repo, new `desktop/` folder | Shares the Go torrent helper, docs and releases |
| Scope of first release | Full parity with the Mac app | User choice |
| Build order | Player → Library → Online → Extras + installers | Each step is usable on its own |
| Look | "Ambient" direction with the labelled sidebar from "Daylight", dark | User choice from mockups (idea 6) |
| Glass | None on Linux/Windows | User choice |
| Linux install | One `install.sh` that works on any distro | User requirement |
| Windows install | Setup `.exe` | Normal for Windows |

## Part A: rename the Mac app

The Mac app keeps working for existing users; nothing they saved is lost.

- Swift package, target and folders: `Lumen` → `Kinora` (`Sources/Kinora`, `Tests/KinoraTests`, `KinoraApp.swift`).
- All user-visible strings: app name, menus, alerts, settings text, User-Agent (`Kinora <version>`), Now Playing fallback title.
- **Bundle id stays `app.lumen.player`.** Users never see it, and keeping it keeps their settings (UserDefaults), the Keychain entry and file associations.
- Data folders move once. On launch, for each of `~/Library/Application Support/Lumen`, `~/Library/Caches/Lumen` and `~/Pictures/Lumen`: if the `Kinora` folder does not exist and the `Lumen` folder does, rename it. One `FileManager.moveItem` per folder; errors are logged and ignored (the app then starts with an empty folder, same as a new install).
- Torrent helper binary: `lumen-torrent` → `kinora-torrent` (Go module name too). `scripts/bundle.sh` builds `Kinora.app`.
- Updater URL: `shahriyardx/kinora`. The GitHub repo rename is done by the user on GitHub; GitHub redirects the old URL, so v0.2.0 installs still find new releases.
- Docs and assets: README, CONTRIBUTING, PLUGINS, CHANGELOG entry, issue templates, `assets/banner.html`, example plugin. README banner images are re-captured later; until then the old images stay.
- Verification: CI (`macos-26`) builds and runs the tests. This machine is Linux and cannot build the Mac app.

## Part B: Kinora for Linux and Windows

### Source of truth

The Mac app's behaviour is the spec for features. Every screen, menu, setting, default, shortcut, threshold and file format works as in `Sources/Kinora/*.swift` unless this document says otherwise. When porting a feature, read the matching Swift file first: screens, settings and defaults (`Prefs.swift`, `SettingsView.swift`), key bindings (`Keymap.swift`), endpoints (`TMDB.swift`, `SubtitleSearch.swift`, `Updater.swift`), torrent protocol (`Torrents.swift`, `helpers/torrent/main.go`), mpv options (`MPVPlayer.swift`, `Thumbnailer.swift`), parser and library rules (`FilenameParser.swift`, `Library.swift`, `Models.swift`).

### Layout

```
desktop/
  Cargo.toml            one crate, binary "kinora"
  build.rs              cxx-qt-build: QML module, C++ files, resources
  src/
    main.rs             start Qt, single instance, load Main.qml
    core/               pure Rust, no Qt, unit-tested
      models.rs         Title, Item, WishItem, Playlist, Channel
      parser.rs         filename parser (port of FilenameParser.swift)
      library.rs        add/insert/group/progress/sync/enrich
      tmdb.rs           TMDB client + image cache
      wishlist.rs  m3u.rs  opensubs.rs  updater.rs
      torrent.rs        runs kinora-torrent, reads its JSON lines
      prefs.rs          settings.json with the Mac defaults
      keymap.rs  plugins.rs  folders.rs (notify-based watcher)
      palette.rs        poster → ambient colours
    bridge/             cxx-qt QObjects that QML talks to
      app.rs            routing (open files/links), errors, sections
      player.rs         libmpv2 handle, properties, commands, queue
      library_model.rs  list models for grids, rows, episodes
      discover.rs  streams.rs  settings.rs  subtitles.rs
    platform/
      media_keys.rs     souvlaki: MPRIS on Linux, SMTC on Windows
      keep_awake.rs     inhibit screen sleep while playing
      secrets.rs        keyring: Secret Service / Credential Manager
      single_instance.rs  interprocess local socket
  cpp/
    mpvitem.h/.cpp      QQuickFramebufferObject that renders mpv (OpenGL)
    thumbs.h/.cpp       QQuickImageProvider for scrub previews
  qml/                  Main, Sidebar, Home, Grid, TitleDetail, Player,
                        MiniPlayer, Music, Discover, Wishlist, Streams,
                        settings/*, components/*
  fonts/                Bricolage Grotesque, Inter (both OFL)
  packaging/
    linux/install.sh  linux/kinora.desktop  linux/build-tarball.sh
    windows/kinora.iss  (Inno Setup)
```

The `core` module has no Qt types, so it builds and tests with plain `cargo test`.

### Video

- Rust creates the mpv handle (`libmpv2`) and sets the same options as `MPVPlayer.swift`, except `hwdec` (see Settings).
- `MpvItem` (C++) gets the raw `mpv_handle*` from Rust and creates `mpv_render_context` with `MPV_RENDER_API_TYPE_OPENGL` on Qt's render thread, using `QOpenGLContext::getProcAddress`. mpv's update callback schedules `QQuickItem::update()`.
- Qt is told to use OpenGL before the window is created (`QQuickWindow::setGraphicsApi(OpenGL)`); on Windows Qt would otherwise pick Direct3D.
- mpv events: the wakeup callback queues a drain onto the Qt thread (`cxx-qt` thread queue). Same observed properties and event handling as the Mac app.
- Scrub previews: a second headless mpv handle in Rust with the Mac thumbnailer options (`hwdec=auto-copy` instead of `videotoolbox-copy`). Frames from `screenshot-raw` become a `QImage` served by `thumbs` (`image://thumbs/<time>`). Only the newest request is kept.

### Threads and network

- One tokio runtime for HTTP (`reqwest`). Results return to the Qt thread through the `cxx-qt` thread queue.
- TMDB, OpenSubtitles, GitHub releases, M3U fetch and `.torrent` download work as in the Mac app (same endpoints, auth rules and error texts). User-Agent `Kinora <version>`.
- "Network became available" (Mac `NWPathMonitor`) is replaced by retrying enrichment on launch, on every "Refresh Metadata" and every 10 minutes while titles are pending.

### Files

| | Linux | Windows |
|---|---|---|
| Data (library.json, wishlist.json, streams.json, settings.json, images/, Plugins/) | `$XDG_DATA_HOME/kinora` (default `~/.local/share/kinora`) | `%APPDATA%\Kinora` |
| Cache (torrents/, subtitles/) | `$XDG_CACHE_HOME/kinora` | `%LOCALAPPDATA%\Kinora\cache` |
| Screenshots | `$XDG_PICTURES_DIR/Kinora` | `Pictures\Kinora` |

- JSON with `serde`, same fields as the Mac types. Dates are written as RFC 3339 strings. The desktop app does not read Mac data files (paths differ between machines).
- Settings live in `settings.json`, not in Qt settings. Missing keys take the Mac defaults. "Reset All Settings" resets the same keys as on Mac.
- OpenSubtitles password: system keyring (`keyring` crate), service `kinora`, account `opensubtitles-password`.

### Settings that change on Linux/Windows

- Hardware decoding: `auto-safe` (default), `auto-copy`, `no`.
- "Show in Finder" becomes "Show in folder" (`opener::reveal`).
- Subtitle font list comes from `Qt.fontFamilies()`.
- Everything else, including defaults, matches the Mac app.

### UI

Based on mockup idea 6 ("Ambient with sidebar").

- **Palette tokens:** background `#0b141b`, sidebar `#0f1a22`, text `#f2f5f7`, muted `#97a6b0`, default accent `#7fd3ea`. On Home and Title detail, the hero background and accent come from the poster (`palette.rs`: downscale the poster to 32×32, bucket the colours, take the most common saturated bucket, then derive a light accent and a dark tint). Results are cached in memory per title.
- **Type:** Bricolage Grotesque (800) for titles and section headers, Inter for everything else. Both are bundled.
- **Sidebar** (244 px): logo, Home, Movies (count), Series (count), Streams (count), divider, Discover, Wishlist (count). "Watching N folders" sits at the bottom when folders are watched. The active item is an accent-tinted pill.
- **Home** (the Mac "Continue Watching" section): a hero for the most recent in-progress title (eyebrow, big title, meta line, overview, Resume / Start over, progress bar), then rows: Continue watching (the rest), Recently added. An empty library shows the Mac empty state.
- **Movies, Series, Discover, Wishlist, Streams, Title detail, Fix Match, Open URL, Subtitle search, Settings (9 tabs):** same content and actions as the Mac screens, in this style. Search sits at the top of the main area and filters as on Mac.
- **Player:** no panels. A dark gradient scrim at the bottom with the eyebrow (season/episode), the title, a full-width timeline with chapter ticks and hover preview, then one row of controls (play/pause, skip back/forward, volume, time; on the right: chapter name, speed, subtitles, audio, picture and sound, Up Next, next, full screen). The top row has Back plus the window buttons. Resume toast, HUD toast, auto-hide, subtitle lift, right-click menu, scroll and key handling work as on Mac.
- **Window frame:** frameless with Kinora's own minimize, maximize/full screen and close buttons on both systems. Dragging uses `startSystemMove`, resizing uses `startSystemResize` on the edges. When running under a tiling compositor (`HYPRLAND_INSTANCE_SIGNATURE` or `SWAYSOCK` set) the buttons are hidden.
- **Mini player:** resizes to 420 px wide at the video's aspect ratio and asks to stay on top. On Wayland apps cannot move their own window or force "on top"; there the window only resizes (documented in the README with a Hyprland window-rule example).
- **Music mode:** same as Mac, using the ambient colours from the cover art when there is one.

### Platform features

| Feature | Linux | Windows |
|---|---|---|
| Media keys + Now Playing | MPRIS (souvlaki) | System Media Transport Controls (souvlaki) |
| Keep screen awake | `org.freedesktop.ScreenSaver.Inhibit` over D-Bus | `SetThreadExecutionState` |
| Open files / magnet links from the system | `.desktop` file with MIME types and `x-scheme-handler/magnet` | Installer registers file types and the `magnet:` protocol |
| Second launch with a file | Sent to the running window over a local socket, then the new process exits | same |
| File and folder pickers | QML `FileDialog` / `FolderDialog` (desktop portal) | same (native dialogs) |
| Clipboard (Open URL prefill) | `arboard` | same |
| Folder watching | `notify` crate + the Mac rescan rules (30 s re-check, 10 min timer, skip missing folders) | same |

yt-dlp is not bundled. As on Mac, mpv's ytdl hook uses it when it is on `PATH`; the README tells users how to install it.

### Linux install (`install.sh`)

Must work on any x86_64 distro with glibc 2.41 or newer, without root.

- **Release artifact:** `kinora-<version>-linux-x86_64.tar.gz` (plus a fixed-name copy `kinora-linux-x86_64.tar.gz` for the `releases/latest/download/` URL), a self-contained folder: the `kinora` binary, `kinora-torrent`, Qt libraries, plugins and QML modules, libmpv and its libraries (graphics drivers, glibc, X11/Wayland client libs, ALSA, fonts and OpenSSL come from the host, as in AppImage's excludelist), icon, and a launcher script. Libraries are found through RUNPATH (`patchelf`) and Qt's paths through `bin/qt.conf` rather than `LD_LIBRARY_PATH`/`QT_PLUGIN_PATH`, so they do not leak into programs Kinora starts (browser, file manager, yt-dlp). Built locally with `desktop/packaging/linux/build-tarball.sh --container` inside Debian 13 (glibc 2.41). Older bases do not work: Ubuntu 22.04 (glibc 2.35) ships mpv 0.34 with libmpv client API 1 (the `libmpv2` crate needs API 2); Debian 12 (2.36, mpv 0.35) and Ubuntu 24.04 (2.39, mpv 0.37) predate mpv 0.38's `loadfile <url> <flags> <index> <options>` syntax the player uses. If the player switches to the named-argument form of `loadfile` (works on 0.35+), the container can move to Debian 12 and the baseline to glibc 2.36. Qt is the official 6.12 build from aqtinstall.
- **`install.sh`** (POSIX `sh`), run as `curl -fsSL https://github.com/shahriyardx/kinora/releases/latest/download/install.sh | sh` or from a checkout:
  1. Check the CPU is x86_64 and that `curl` or `wget` and `tar` exist; stop with a clear message if not.
  2. Download the latest release tarball from GitHub (or use `--from <dir|tarball>` for a local build).
  3. Extract to `~/.local/share/kinora/app` (replacing an older install).
  4. Link `~/.local/bin/kinora` to the launcher. Warn if `~/.local/bin` is not on `PATH`.
  5. Install `kinora.desktop` to `~/.local/share/applications` and the icon to `~/.local/share/icons/hicolor/512x512/apps/kinora.png`.
  6. Register MIME types and `x-scheme-handler/magnet` with `xdg-mime`, then run `update-desktop-database` and `gtk-update-icon-cache` if they exist (skip quietly if not).
  7. Print "Kinora <version> installed. Run `kinora` or open it from your app menu."
  - `install.sh --uninstall` removes the app, link, desktop file, icon and MIME links. It keeps the user's library and settings and says where they are.
- No FUSE, no distro packages, no root.

### Windows install

- `kinora-<version>-windows-x64-setup.exe` built with Inno Setup by `desktop/packaging/windows/build.ps1` on a Windows PC: per-user install to `%LOCALAPPDATA%\Programs\Kinora`, Start menu shortcut, file associations (video types, `.torrent`), `magnet:` protocol, uninstaller. Qt is deployed with `windeployqt`, libmpv from the shinchiro `mpv-winbuild-cmake` dev build (`libmpv-2.dll`).
- Not code-signed in v1; SmartScreen will warn. The README says so.

### Updates

The update check reads `shahriyardx/kinora` releases (same logic as Mac). One GitHub release carries all three downloads (the Mac app, the Linux tarball + `install.sh`, the Windows setup). "Download" opens the release page.

### Errors

- Same user-facing error texts as the Mac app (playback failed, TMDB key rejected, offline notice, OpenSubtitles errors, torrent errors, playlist fetch errors).
- Missing `kinora-torrent`: torrent actions show "Torrent support is not installed."
- No OpenGL 3.2 context: show a dialog "Kinora needs OpenGL 3.2 graphics drivers." and exit.

### Testing

- `cargo test` covers `core`: ports of every Mac test (parser cases, M3U parsing, library grouping/dedupe/progress thresholds/resumeItem/reload, wishlist, keymap rebinding, folder sync incl. offline folder) plus palette extraction and settings defaults/round-trip.
- `desktop/packaging/linux/test-install.sh <tarball>`: install from the freshly built tarball into a temp `HOME`, check the files exist, run `kinora --version`, uninstall, check they are gone and user data is kept. Run locally, also in Fedora and Ubuntu containers to check "any distro".
- Linux and Windows apps are built and tested locally (`build-tarball.sh --container`; `desktop/packaging/windows/build.ps1` runs `cargo test --workspace` and makes the installer), not in CI; the macOS CI job stays as is.
- Manual checks per build step on Hyprland, and on Windows before release.

### Out of scope for v1

ARM builds, Flatpak/Snap/AUR packages, code signing, auto-install of updates, reading Mac library files, bundling yt-dlp.

## Build steps

0. **Rename** the Mac app (Part A).
1. **Player:** window, frameless chrome, mpv rendering, open file / drag and drop / command line, controls, keys, scroll, menus, tracks, toasts, previews, resume, settings that affect playback, single instance.
2. **Library:** parser, add/group, TMDB enrichment, images, palette, Home/Movies/Series/Title detail/Fix Match, progress, watched folders, Library settings.
3. **Online:** Open URL routing, M3U streams, torrents via `kinora-torrent`, Discover, Wishlist, subtitle search with keyring.
4. **Extras and release:** media keys, keep awake, mini player, music mode, plugins, keymap editor, updater, `install.sh` + tarball, Windows installer, local build scripts, README.
