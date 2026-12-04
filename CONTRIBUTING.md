# Contributing to Kinora

Thanks for helping. Bug reports, fixes and ideas are all welcome.

## Reporting bugs

Open an [issue](https://github.com/shahriyardx/kinora/issues) with:
- your macOS version and Kinora version
- what you did, what you expected, what happened
- the video format (`ffprobe` output helps) if it is a playback problem

## Building from source

Kinora is one app for macOS, Linux and Windows: Rust, Qt Quick and libmpv. Build steps for each system, including the Mac DMG, are in [docs/building.md](docs/building.md). How the code fits together is in [docs/architecture.md](docs/architecture.md).

Run the logic tests (no Qt needed):

```sh
cargo test -p kinora-core
```

Open a file silently from the command line while testing:

```sh
target/release/kinora --mute movie.mkv
```

## Project layout

| Path | Purpose |
| --- | --- |
| `crates/kinora-core/` | All logic with no UI: library, metadata, streams, playback rules, services, settings. Unit tests live here |
| `crates/kinora/` | The Qt app: `src/bridge/` (Rust objects the QML talks to), `src/platform/` (per-system code), `cpp/` (video item), `qml/` (interface), `fonts/` |
| `packaging/` | `macos/`, `linux/` and `windows/` build and installer scripts |
| `helpers/torrent/` | Go helper that serves torrent files over local HTTP |
| `assets/` | `icons/` (app icon and logo source), `marketing/` (README banner and screenshots) |
| `docs/` | Building, architecture, plugin guide, design notes |
| `examples/plugins/` | Sample mpv script plugin |
| `plugins/` | Official plugins (mpv scripts), the store's community list and its build script |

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

All three apps ship in one GitHub release with the same version (`Cargo.toml` at the repo root). Build each one as described in [docs/building.md](docs/building.md), then upload the files listed there to one `vX.Y.Z` release.
