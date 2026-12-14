#!/bin/bash
# Downloads the Mac build's Qt and libmpv into build/macos-deps (once), instead of Homebrew's, whose
# libraries only run on the newest macOS. `build.sh` calls this.
#   Qt 6.12.1, the official build (runs on macOS 14.4+), through aqtinstall.
#   libmpv 0.42 with its libraries, IINA's build for macOS 12+ (with LuaJIT, so yt-dlp and plugins
#   work), each file checked against packaging/macos/mpv-libs.sha256, and mpv's own headers.
#   The ffmpeg program for Compress, built from the FFmpeg release IINA's libraries are (9.0.2).
set -euo pipefail
cd "$(dirname "$0")/../.."
deps=build/macos-deps
qt_version=6.12.1
mpv_version=0.42.0
# IINA's libav* are FFmpeg 9.0.2 (every library is x.1.102); the program must match them exactly.
ffmpeg_version=9.0.2
ffmpeg_sha256=8c3850283eb25fa026482078a04051e0be17347b09ef81a0849bec15a96e002e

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

# Compress: only the ffmpeg program, linked to @rpath/libav*.dylib, so in the app it runs on IINA's
# FFmpeg libraries (with their SVT-AV1 and VideoToolbox encoders) that libmpv already brings.
# Its own build of the libraries has no codecs and is never shipped.
ffmpeg_out=$deps/ffmpeg/$ffmpeg_version
if [ ! -x "$ffmpeg_out/ffmpeg" ]; then
    src=$deps/ffmpeg/src
    rm -rf "$src" && mkdir -p "$src"
    curl -fsSL -o "$src.tar.xz" "https://ffmpeg.org/releases/ffmpeg-$ffmpeg_version.tar.xz"
    echo "$ffmpeg_sha256  $src.tar.xz" | shasum -a 256 -c --quiet || {
        echo "ffmpeg-$ffmpeg_version.tar.xz does not match its pinned SHA-256. Not building it." >&2
        exit 1
    }
    tar -xJf "$src.tar.xz" -C "$src" --strip-components 1
    (cd "$src" && ./configure --disable-everything --disable-autodetect --disable-doc --disable-debug \
        --disable-ffplay --disable-ffprobe --enable-shared --disable-static --install-name-dir='@rpath' \
        --extra-ldflags='-Wl,-rpath,@executable_path/../Frameworks -Wl,-headerpad_max_install_names' \
        >/dev/null && make -j"$(sysctl -n hw.ncpu)" ffmpeg >/dev/null)
    mkdir -p "$ffmpeg_out"
    cp "$src/ffmpeg" "$ffmpeg_out/ffmpeg"
    rm -rf "$src" "$src.tar.xz"
fi
# build.sh bundles this one.
ln -sf "$ffmpeg_version/ffmpeg" "$deps/ffmpeg/ffmpeg"
