# Building Kinora for Linux and Windows

The Linux and Windows apps live in this folder (Rust + Qt Quick + libmpv). Release builds are made
on a developer machine, not in CI.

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
