#!/bin/bash
# Downloads the Mac build's Qt and libmpv into build/macos-deps (once), instead of Homebrew's, whose
# libraries only run on the newest macOS. `build.sh` calls this.
#   Qt 6.12.1, the official build (runs on macOS 14.4+), through aqtinstall.
#   libmpv 0.42 with its libraries, IINA's build for macOS 12+ (with LuaJIT, so yt-dlp and plugins
#   work), each file checked against packaging/macos/mpv-libs.sha256, and mpv's own headers.
set -euo pipefail
cd "$(dirname "$0")/../.."
deps=build/macos-deps
qt_version=6.12.1
mpv_version=0.42.0

if [ ! -x "$deps/Qt/$qt_version/macos/bin/qmake" ]; then
    command -v uvx >/dev/null || { echo "Missing uv (brew install uv)." >&2; exit 1; }
    # The same pinned aqtinstall commit as the Windows build (see packaging/windows/build.ps1).
    uvx --from "aqtinstall @ git+https://github.com/miurahr/aqtinstall@4c759852b1108cc801d8e24979136b895b5155d4" \
        aqt install-qt -O "$deps/Qt" mac desktop "$qt_version" clang_64
fi

lib=$deps/mpv/lib
if ! (cd "$lib" 2>/dev/null && shasum -a 256 -c --quiet "$OLDPWD/packaging/macos/mpv-libs.sha256" 2>/dev/null); then
    mkdir -p "$lib"
    # A pinned third-party build, checked by hash: a newer or replaced file must never end up inside
    # the app unnoticed. To update, download the new set and regenerate mpv-libs.sha256.
    awk '{ print $2 }' packaging/macos/mpv-libs.sha256 | while read -r f; do
        curl -fsSL -o "$lib/$f" "https://iina.io/dylibs/arm64/$f"
    done
    (cd "$lib" && shasum -a 256 -c --quiet "$OLDPWD/packaging/macos/mpv-libs.sha256") || {
        echo "The mpv libraries from iina.io do not match packaging/macos/mpv-libs.sha256. Not using them." >&2
        exit 1
    }
fi
# The libmpv2 crate links "mpv".
ln -sf libmpv.2.dylib "$lib/libmpv.dylib"

inc=$deps/mpv/include/mpv
if [ ! -f "$inc/render_gl.h" ]; then
    mkdir -p "$inc"
    for h in client.h render.h render_gl.h stream_cb.h; do
        curl -fsSL -o "$inc/$h" "https://raw.githubusercontent.com/mpv-player/mpv/v$mpv_version/include/mpv/$h"
    done
fi
