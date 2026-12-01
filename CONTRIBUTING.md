# Contributing to Lumen

Thanks for helping. Bug reports, fixes and ideas are all welcome.

## Reporting bugs

Open an [issue](https://github.com/shahriyardx/lumen/issues) with:
- your macOS version and Lumen version
- what you did, what you expected, what happened
- the video format (`ffprobe` output helps) if it is a playback problem

## Building from source

Requirements: macOS 26+, Xcode 26+ (Swift 6.2), [Homebrew](https://brew.sh), and [Go](https://go.dev) for torrent support (without Go the app still builds, minus torrents).

```sh
brew install mpv dylibbundler go yt-dlp
git clone https://github.com/shahriyardx/lumen.git
cd lumen
swift build                 # debug build
swift test                  # run the tests
./scripts/bundle.sh         # build/Lumen.app with libmpv bundled inside
open build/Lumen.app
```

`bundle.sh` signs ad hoc, so macOS asks again for access to folders like Downloads after every rebuild. Signing with your own developer certificate avoids that.

Open a file silently from the command line while testing:

```sh
build/Lumen.app/Contents/MacOS/Lumen --mute movie.mkv
```

## Project layout

| Path | Purpose |
| --- | --- |
| `Sources/CMPV` | System library target exposing the libmpv headers |
| `Sources/Lumen/MPVPlayer.swift` | libmpv wrapper: state, events, preferences |
| `Sources/Lumen/MPVView.swift` | OpenGL render layer that hosts the video |
| `Sources/Lumen/PlayerView.swift` | Player UI, controls, key and mouse handling |
| `Sources/Lumen/Library.swift`, `Models.swift` | Library storage, progress, metadata matching |
| `Sources/Lumen/FilenameParser.swift` | Title, year, season and episode from file names |
| `Sources/Lumen/TMDB.swift` | TMDB client and offline image store |
| `Sources/Lumen/Streams.swift`, `StreamsView.swift` | M3U parser, saved playlists, Streams and Open URL UI |
| `Sources/Lumen/Torrents.swift`, `helpers/torrent/` | Torrent manager and the Go helper that serves files over local HTTP |
| `Sources/Lumen/Wishlist.swift`, `DiscoverView.swift` | TMDB browse and the wishlist |
| `Sources/Lumen/Thumbnailer.swift` | Timeline preview pictures from a second headless mpv |
| `Sources/Lumen/FolderWatcher.swift` | FSEvents wrapper for watched folders (sync logic is `Library.sync`) |
| `Sources/Lumen/Plugins.swift`, `Keymap.swift` | mpv script plugins, rebindable keys |
| `Sources/Lumen/MediaSession.swift`, `Updater.swift` | Media keys and Now Playing, update check |
| `Sources/Lumen/SettingsView.swift`, `Prefs.swift` | Settings UI and defaults |
| `Tests/LumenTests` | Parser and library tests |
| `scripts/` | App bundle and icon scripts |

## Making changes

1. Fork the repo and create a branch.
2. Keep the change focused. Match the style of the surrounding code.
3. Add or update a test when you change the parser, library or progress logic.
4. Run `swift test`. Run the app and try the feature by hand, since most of Lumen is UI.
5. Open a pull request that says what changed and why. Screenshots help for UI changes.

## Ground rules

- New code is licensed GPL-3.0-or-later, like the rest of the project.
- Do not commit API keys, personal libraries or media files.
- Keep the app working offline once a title has been looked up.

## Releasing (maintainers)

```sh
./scripts/bundle.sh
S=$(mktemp -d) && cp -R build/Lumen.app $S/ && ln -s /Applications $S/Applications
hdiutil create -volname Lumen -srcfolder $S -format UDZO build/Lumen-X.Y.Z-macos-arm64.dmg
gh release create vX.Y.Z build/Lumen-X.Y.Z-macos-arm64.dmg --title "Lumen X.Y.Z"
```
