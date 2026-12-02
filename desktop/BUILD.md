# Building Kinora for macOS, Linux and Windows

The shared app lives in this folder (Rust + Qt Quick + libmpv). Release builds are made
on a developer machine, not in CI.

## macOS (Apple Silicon)

Install Xcode Command Line Tools, a current Rust toolchain, and the Homebrew dependencies.

```sh
brew install qtbase qtdeclarative qtsvg mpv go
desktop/packaging/macos/build.sh
```

The script builds an ad-hoc signed DMG in `dist/`. The first launch of the Qt app imports the
SwiftUI library, streams, wishlist, learned intros, artwork, plugins and preferences to
`~/Library/Application Support/Kinora/desktop`. The SwiftUI copy remains available for rollback.
The bundle's minimum macOS version follows the binaries on the build machine. Build on the oldest
macOS version you intend to support and verify the resulting DMG there.

## Linux (needs podman or docker)

```sh
sh desktop/packaging/linux/build-tarball.sh --container   # dist/kinora-<version>-linux-x86_64.tar.gz
sh desktop/packaging/linux/test-install.sh dist/kinora-<version>-linux-x86_64.tar.gz
sh desktop/packaging/linux/install.sh --from dist/kinora-<version>-linux-x86_64.tar.gz
```

`--container` builds inside Debian 12, so the result runs on glibc 2.36 and newer. Without it the
script uses your own Rust, Go, `patchelf` and Qt 6, and the result only runs on your glibc or newer.

## Windows (PowerShell, from the repo folder)

```powershell
powershell -ExecutionPolicy Bypass -File desktop\packaging\windows\build.ps1
```

It checks for Visual Studio Build Tools, Rust (MSVC), Go, Python, 7-Zip and Inno Setup and prints
the `winget` command for anything missing. It downloads Qt and libmpv into `build\windows-deps`,
runs the tests, and writes `dist\kinora-<version>-windows-x64-setup.exe`.

## Release files

Upload to one GitHub release:
- `dist/kinora-<version>-linux-x86_64.tar.gz`, `dist/kinora-linux-x86_64.tar.gz` (fixed name that
  `install.sh` downloads) and `dist/install.sh`
- `dist\kinora-<version>-windows-x64-setup.exe`
- `dist/kinora-<version>-macos-arm64.dmg`

In-app updates install `kinora-linux-x86_64.tar.gz` or the Windows setup from the latest release,
after checking each file against the SHA-256 digest GitHub lists for it. They only replace copies
installed by `install.sh` or the setup; any other copy gets a link to the release page.

## Hyprland and other Wayland compositors

Apps cannot move their own window or keep it on top there, so the mini player only shrinks the
window. To float and pin it, add window rules for the class `kinora`, for example:

```ini
windowrule = match:class kinora, float on
windowrule = match:class kinora, pin on
```
