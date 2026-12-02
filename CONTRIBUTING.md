# Contributing to Kinora

Thanks for helping. Bug reports, fixes and ideas are all welcome.

## Reporting bugs

Open an [issue](https://github.com/shahriyardx/kinora/issues) with:
- your macOS version and Kinora version
- what you did, what you expected, what happened
- the video format (`ffprobe` output helps) if it is a playback problem

## Building from source

Kinora is one app for macOS, Linux and Windows: Rust, Qt Quick and libmpv, in `desktop/`. Build steps for each system, including the Mac DMG, are in [desktop/BUILD.md](desktop/BUILD.md).

Run the shared logic tests (no Qt needed):

```sh
cd desktop && cargo test -p kinora-core
```

Open a file silently from the command line while testing:

```sh
desktop/target/release/kinora --mute movie.mkv
```

## Project layout

| Path | Purpose |
| --- | --- |
| `desktop/core/` | Shared logic, no UI: library, TMDB, parser, M3U, torrents, updater, settings. Unit tests live here |
| `desktop/src/bridge/` | Rust objects the QML talks to: player, library, streams, settings |
| `desktop/src/platform/` | Per-system code: media keys, keep awake, single instance, macOS import |
| `desktop/cpp/` | The libmpv video item and small Qt helpers |
| `desktop/qml/` | The interface |
| `desktop/packaging/` | macOS, Linux and Windows packaging scripts |
| `helpers/torrent/` | Go helper that serves torrent files over local HTTP |
| `examples/plugins/`, `PLUGINS.md` | mpv script plugins |

## Making changes

1. Fork the repo and create a branch.
2. Keep the change focused. Match the style of the surrounding code.
3. Add or update a test when you change the parser, library or progress logic.
4. Run `cargo test -p kinora-core`. Run the app and try the feature by hand, since most of Kinora is UI.
5. Open a pull request that says what changed and why. Screenshots help for UI changes.

## Ground rules

- New code is licensed GPL-3.0-or-later, like the rest of the project.
- Do not commit API keys, personal libraries or media files.
- Keep the app working offline once a title has been looked up.

## Releasing (maintainers)

All three apps ship in one GitHub release with the same version (`desktop/Cargo.toml`). Build each one as described in [desktop/BUILD.md](desktop/BUILD.md), then upload the files listed there to one `vX.Y.Z` release.
