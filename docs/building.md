# Building Kinora for macOS, Linux and Windows

The app is a Cargo workspace (Rust + Qt Quick + libmpv): `crates/kinora` is the app, `crates/kinora-core` the shared logic. Release builds are made
on a developer machine, not in CI.

## macOS (Apple Silicon)

Install Xcode Command Line Tools, a current Rust toolchain, Go and uv (`brew install go uv`).

```sh
packaging/macos/build.sh
```

The first run of `packaging/macos/deps.sh` (called by the build) downloads into `build/macos-deps`: the official Qt
6.12.1 through aqtinstall, and IINA's libmpv 0.42 build with its libraries (LuaJIT, so yt-dlp and plugins work), each
file checked against `packaging/macos/mpv-libs.sha256`. Homebrew's Qt and mpv are not used for releases: Homebrew
builds them only for the newest macOS, and the app could not run on anything older. For day-to-day development,
`cargo run -p kinora` with Homebrew's `qtbase qtdeclarative qtsvg mpv` still works.

The script builds an ad-hoc signed DMG in `dist/`, with a styled window (background picture, arrow, icon
positions) made by [dmgbuild](https://github.com/dmgbuild/dmgbuild) through `uvx`; without `uv` it falls back to a
plain disk image. The picture is `packaging/macos/dmg/background.tiff`; redraw it with
`swift packaging/macos/dmg/make-background.swift`. It fails if the bundle still links to libraries outside
itself. The first launch imports the old SwiftUI app's library, streams, wishlist,
learned intros, artwork, plugins and preferences into `~/Library/Application Support/Kinora/desktop`.
It is a one-time copy: the old files stay where they were, but later changes to them are not picked up.

The oldest supported macOS is `minimum_macos` in `build.sh` (15.0). The build targets it and fails if any file
in the bundle needs a newer macOS (the official Qt needs 14.4, the mpv libraries 12), then writes it to
`LSMinimumSystemVersion`. Keep the README's Mac line in step with it.

The Mac DMG is built on a Mac, not on GitHub (its Mac runners are often unavailable), and added to the
release with `gh release upload v<version> dist/kinora-<version>-macos-arm64.dmg`.

In-app updates work for a copy in a writable folder such as Applications: the app downloads the DMG,
checks it against the SHA-256 GitHub lists, copies the new app next to the old one, checks its
signature and swaps it in after Kinora quits. A copy running from the disk image gets the release page.

## Linux (needs podman or docker)

```sh
sh packaging/linux/build-tarball.sh --container   # dist/kinora-<version>-linux-<arch>.tar.gz
sh packaging/linux/test-install.sh dist/kinora-<version>-linux-<arch>.tar.gz
sh packaging/linux/install.sh --from dist/kinora-<version>-linux-<arch>.tar.gz
```

`--container` builds inside Debian 12, so the result runs on glibc 2.36 and newer. Without it the
script uses your own Rust, Go, `patchelf` and Qt 6, and the result only runs on your glibc or newer.

## Windows (PowerShell, from the repo folder)

```powershell
powershell -ExecutionPolicy Bypass -File packaging\windows\build.ps1
```

It checks for Visual Studio Build Tools, Rust (MSVC), Go, Python, 7-Zip and Inno Setup and prints
the `winget` command for anything missing. It downloads Qt and libmpv into `build\windows-deps`,
runs the tests, and writes `dist\kinora-<version>-windows-x64-setup.exe`.

## Making a release

All builds are made locally; the GitHub Release workflow only runs when started by hand.

1. Set `version` in `Cargo.toml`, rename the CHANGELOG's "Unreleased" heading to `## <version> - <date>`, commit and push.
2. Linux x86_64: `sh packaging/linux/build-tarball.sh --container`, then `sh packaging/linux/test-install.sh dist/kinora-<version>-linux-x86_64.tar.gz`.
3. Linux ARM64 on an x86_64 machine: `sh packaging/linux/build-tarball.sh --container aarch64` (QEMU emulation through
   binfmt, slow).
4. Windows: `packaging\windows\build.ps1` on a Windows PC or VM; copy `dist\kinora-<version>-windows-x64-setup.exe` into `dist/`.
5. `git tag v<version> && git push origin v<version>`, then
   `gh release create v<version> --title "Kinora <version>" --notes "<the CHANGELOG section>" --verify-tag` with the files below.
6. `sh packaging/release-manifest.sh <version>`: writes and uploads `latest.json` (the update check reads it).
7. Mac: build the DMG on a Mac, `gh release upload v<version> dist/kinora-<version>-macos-arm64.dmg`, then run
   `sh packaging/release-manifest.sh <version>` again so `latest.json` lists the DMG. Do the same after adding
   any file later (for example the ARM64 tarball).

## Release files

Upload to one GitHub release:
- `dist/kinora-<version>-linux-<arch>.tar.gz`, `dist/kinora-linux-<arch>.tar.gz` (fixed name that
  `install.sh` downloads) and `dist/install.sh`
- `dist\kinora-<version>-windows-x64-setup.exe`
- `dist/kinora-<version>-macos-arm64.dmg` (an older Swift-era DMG with the same name is replaced: `gh release upload --clobber`)

In-app updates install `kinora-linux-<arch>.tar.gz`, the Windows setup or the Mac DMG from the latest release,
after checking each file against the SHA-256 digest GitHub lists for it. They only replace copies
installed by `install.sh` or the setup; any other copy gets a link to the release page.

## Hyprland and other Wayland compositors

Apps cannot move their own window or keep it on top there, so the mini player only shrinks the
window. To float and pin it, add window rules for the class `kinora`, for example:

```ini
windowrule = match:class kinora, float on
windowrule = match:class kinora, pin on
```
