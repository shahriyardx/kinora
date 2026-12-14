#!/bin/sh
# Builds dist/kinora-<version>-linux-<arch>.tar.gz (x86_64 or aarch64, this machine's): one folder with
# Kinora, its Qt and libmpv, and install.sh. Also writes dist/kinora-linux-<arch>.tar.gz
# (fixed name for the releases/latest/download URL install.sh uses) and
# dist/install.sh.
#
#   sh build-tarball.sh --container   release build, runs on glibc 2.36+ (ARM64: 2.39+) (needs podman or docker)
#   sh build-tarball.sh --container aarch64   the ARM64 tarball on an x86_64 machine, under QEMU emulation (slow)
#   sh build-tarball.sh               build with this machine's tools; runs on its glibc or newer
#
# The tarball only runs on the build machine's glibc or newer. The container is
# Debian 12 (glibc 2.36, mpv 0.35): the oldest base whose libmpv has client
# API 2, which the libmpv2 crate needs (Ubuntu 22.04's mpv 0.34 does not).
# Without --container it needs cargo, go, patchelf, and Qt 6 via $QMAKE or
# qmake6/qmake on PATH.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
version=$(sed -n 's/^version *= *"\(.*\)"/\1/p' "$repo/Cargo.toml" | head -n 1)
arch=$(uname -m)
# `--container aarch64` on an x86_64 machine builds the ARM64 tarball under QEMU emulation
# (needs qemu-user-static / binfmt for aarch64; slow, but no ARM machine needed).
if [ "${1:-}" = --container ] && [ -n "${2:-}" ] && [ "$2" != "$arch" ]; then
    arch=$2
fi
case $arch in
x86_64) qt_host=linux qt_arch=linux_gcc_64 qt_dir=gcc_64 go_arch=amd64 ld_tag=x86-64 base=debian:12 platform="--platform linux/amd64" ;;
# Qt's ARM64 build is made on Ubuntu 24.04 and does not run on older glibc, so this one needs glibc 2.39+.
aarch64 | arm64) arch=aarch64 qt_host=linux_arm64 qt_arch=linux_gcc_arm64 qt_dir=gcc_arm64 go_arch=arm64 ld_tag=AArch64 base=ubuntu:24.04 platform="--platform linux/arm64" ;;
*) echo "Kinora for Linux builds on x86_64 or aarch64, not $arch." >&2; exit 1 ;;
esac

if [ "${1:-}" = --container ]; then
    engine=$(command -v podman || command -v docker) || {
        echo "--container needs podman or docker." >&2
        exit 1
    }
    qt_version=6.12.1
    go_version=$(sed -n 's/^go //p' "$repo/helpers/torrent/go.mod")
    ctx=$(mktemp -d)
    trap 'rm -rf "$ctx"' EXIT
    # The libxcb*/wayland/xkbcommon/glib packages are what the official Qt
    # binaries link to; they must be present so they can be found and bundled.
    cat >"$ctx/Dockerfile" <<EOF
FROM docker.io/library/$base
ENV DEBIAN_FRONTEND=noninteractive RUSTUP_HOME=/opt/rustup CARGO_HOME=/opt/cargo \
    QMAKE=/opt/Qt/$qt_version/$qt_dir/bin/qmake \
    PATH=/opt/cargo/bin:/usr/local/go/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential lld pkg-config curl ca-certificates git file patchelf python3-venv ffmpeg \
    libmpv-dev libgl-dev libegl-dev libfontconfig1 libfreetype6 libdbus-1-3 libglib2.0-0 \
    libxkbcommon0 libxkbcommon-x11-0 libwayland-client0 libwayland-cursor0 libwayland-egl1 \
    libx11-xcb1 libxcb-cursor0 libxcb-icccm4 libxcb-image0 libxcb-keysyms1 libxcb-randr0 \
    libxcb-render-util0 libxcb-shape0 libxcb-shm0 libxcb-sync1 libxcb-xfixes0 \
    libxcb-xinerama0 libxcb-xinput0 libxcb-xkb1
RUN python3 -m venv /opt/aqt && /opt/aqt/bin/pip install --quiet aqtinstall==3.3.0 \
    && /opt/aqt/bin/aqt install-qt -O /opt/Qt $qt_host desktop $qt_version $qt_arch
RUN curl -fsSL https://sh.rustup.rs | sh -s -- -y --profile minimal
RUN curl -fsSL https://go.dev/dl/go$go_version.linux-$go_arch.tar.gz | tar -C /usr/local -xz
EOF
    # Always this CPU's base image: one name (debian:12) is shared by every CPU type, and a
    # container test for another CPU can leave that one behind under it.
    # shellcheck disable=SC2086 # $platform is one --platform option
    "$engine" build $platform -t kinora-build:debian12-$arch "$ctx"
    # Docker runs as real root, so hand the files back to the caller afterwards
    # (rootless podman's root already is the caller).
    own=true
    case $engine in */docker) own="chown -R $(id -u):$(id -g) /src/dist /src/target/linux-$arch" ;; esac
    # Separate target dir: objects built against Debian's glibc must not mix
    # with the host's. Caches live in named volumes.
    # shellcheck disable=SC2086
    "$engine" run --rm $platform -v "$repo:/src" -v kinora-cargo:/opt/cargo/registry -v kinora-go:/root/go \
        -e CARGO_TARGET_DIR=/src/target/linux-$arch kinora-build:debian12-$arch \
        sh -c "sh /src/packaging/linux/build-tarball.sh; s=\$?; $own 2>/dev/null; exit \$s"
    exit
fi

QMAKE=${QMAKE:-$(command -v qmake6 || command -v qmake)}
export QMAKE # cxx-qt-build uses the same Qt
qt_libs=$("$QMAKE" -query QT_INSTALL_LIBS)
qt_plugins=$("$QMAKE" -query QT_INSTALL_PLUGINS)
qt_qml=$("$QMAKE" -query QT_INSTALL_QML)
qt_libexec=$("$QMAKE" -query QT_INSTALL_LIBEXECS)

out=$repo/dist
app=$out/kinora
rm -rf "$app"
mkdir -p "$app/bin" "$app/lib" "$app/plugins" "$app/qml"

(cd "$repo" && cargo build --release -p kinora)
cp "${CARGO_TARGET_DIR:-$repo/target}/release/kinora" "$app/bin/"
# Static, so the helper does not depend on the host's glibc at all.
(cd "$repo/helpers/torrent" && CGO_ENABLED=0 go build -trimpath -buildvcs=false -ldflags "-s -w" -o "$app/bin/kinora-torrent" .)
# Compress: the distro's ffmpeg program (well under 1 MB) on the same FFmpeg libraries libmpv uses.
cp "$(command -v ffmpeg)" "$app/bin/ffmpeg"

# Qt plugins. Same layout as a Qt install, so the RUNPATHs Qt's own plugins
# carry ($ORIGIN/../../lib) point at our lib/.
copy_plugins() { # dir pattern...
    d=$1
    shift
    mkdir -p "$app/plugins/$d"
    for p in "$@"; do
        for f in "$qt_plugins/$d"/$p; do
            [ -e "$f" ] && cp "$f" "$app/plugins/$d/"
        done
    done
    return 0
}
copy_plugins platforms 'libqwayland*.so' libqxcb.so
copy_plugins platformthemes libqxdgdesktopportal.so
copy_plugins platforminputcontexts '*.so'
copy_plugins wayland-shell-integration '*.so'
copy_plugins wayland-decoration-client '*.so'
copy_plugins wayland-graphics-integration-client '*.so'
copy_plugins xcbglintegrations '*.so'
copy_plugins imageformats '*.so'
copy_plugins iconengines '*.so'
copy_plugins tls '*.so'
find "$app/plugins" -type d -empty -delete

# QML modules the app imports, with their dependencies. Only each module's own
# files: its submodules are separate entries when they are needed.
"$qt_libexec/qmlimportscanner" -rootPath "$repo/crates/kinora/qml" -importPath "$qt_qml" |
    sed -n 's/^ *"path": "\(.*\)",*$/\1/p' | sort -u | while read -r m; do
    case $m in
    # Styles the app never uses (it imports Controls.Basic; Qt's dialogs use Fusion on Linux).
    */QtQuick/Controls/Material* | */QtQuick/Controls/Universal* | */QtQuick/Controls/Imagine* | \
        */QtQuick/Controls/FluentWinUI3*) continue ;;
    "$qt_qml"/*) ;;
    *) continue ;;
    esac
    mkdir -p "$app/qml/${m#"$qt_qml"/}"
    find "$m" -maxdepth 1 -type f -exec cp {} "$app/qml/${m#"$qt_qml"/}/" \;
done

cat >"$app/bin/qt.conf" <<'EOF'
[Paths]
Prefix = ..
Libraries = lib
Plugins = plugins
QmlImports = qml
EOF

# Libraries that must come from the host: glibc, the C++ runtime and graphics
# drivers (Mesa loads into our process with its own needs), X11/xcb/wayland
# client libs, fonts, and the libraries that load host plugins of their own
# version: libva/vdpau (video drivers), ALSA and PipeWire (audio plugins).
# Same idea as AppImage's excludelist.
host_lib() {
    case $1 in
    ld-linux* | libc.so* | libm.so* | libdl.so* | libpthread.so* | librt.so* | libresolv.so* | \
        libutil.so* | libanl.so* | libmvec.so* | libnss_* | libBrokenLocale* | libthread_db*) ;;
    libgcc_s.so* | libstdc++.so*) ;;
    libGL.so* | libGLX* | libGLdispatch* | libOpenGL* | libEGL.so* | libGLES* | libgbm* | libdrm.so* | \
        libglapi* | libvulkan*) ;;
    libX11.so* | libX11-xcb* | libXext.so* | libXau* | libXdmcp* | libxshmfence*) ;;
    libxcb.so* | libxcb-dri2* | libxcb-dri3* | libxcb-glx* | libxcb-present* | libxcb-randr* | \
        libxcb-render.so* | libxcb-shape* | libxcb-shm* | libxcb-sync* | libxcb-xfixes* | libxcb-xkb*) ;;
    libwayland-*) ;;
    libva.so* | libva-*.so* | libvdpau.so* | libpipewire-* | libasound.so*) ;;
    libfontconfig* | libfreetype* | libharfbuzz.so* | libexpat* | libz.so* | libzstd* | \
        libp11-kit* | libcom_err* | libgpg-error* | libuuid* | libICE* | \
        libSM* | libusb-1.0*) ;;
    *) return 1 ;;
    esac
}

# ldd lists the whole dependency closure, so one pass over everything we ship
# is enough. LD_LIBRARY_PATH makes it resolve Qt from the Qt we built with.
LD_LIBRARY_PATH="$qt_libs" find "$app/bin/kinora" "$app/bin/ffmpeg" "$app/plugins" "$app/qml" -type f \
    \( -name '*.so*' -o -path "$app/bin/kinora" -o -path "$app/bin/ffmpeg" \) -exec ldd {} \; >"$out/ldd.txt"
if grep -q "not found" "$out/ldd.txt"; then
    grep "not found" "$out/ldd.txt" | sort -u >&2
    echo "Missing libraries on the build host (see above)." >&2
    exit 1
fi
awk '$2 == "=>" && $3 ~ /^\// { print $1, $3 }' "$out/ldd.txt" | sort -u | while read -r name path; do
    host_lib "$name" || cp -L "$path" "$app/lib/$name"
done
rm "$out/ldd.txt"
# Qt opens libssl at runtime, so ldd does not list it. Bundled, not taken from
# the host, because distros are moving to OpenSSL 4 (Fedora 45 has no libssl.so.3).
for l in libssl.so.3 libcrypto.so.3; do
    cp -L "$(ldconfig -p | awk -v l="$l" '$1 == l && $0 ~ t { print $NF; exit }' t="$ld_tag")" "$app/lib/$l"
done

# Our own RUNPATHs: the binary finds lib/, and every bundled library finds its
# neighbours, without LD_LIBRARY_PATH leaking into programs Kinora starts.
# shellcheck disable=SC2016 # $ORIGIN is for the dynamic loader, not the shell
patchelf --set-rpath '$ORIGIN/../lib' "$app/bin/kinora"
# shellcheck disable=SC2016
patchelf --set-rpath '$ORIGIN/../lib' "$app/bin/ffmpeg"
# shellcheck disable=SC2016
for f in "$app"/lib/*; do
    patchelf --set-rpath '$ORIGIN' "$f"
done

cp "$here/launcher.sh" "$app/kinora"
cp "$here/kinora.desktop" "$here/kinora.png" "$here/install.sh" "$app/"
cp "$repo/LICENSE" "$app/"
chmod +x "$app/kinora" "$app/install.sh"

tarball=$out/kinora-$version-linux-$arch.tar.gz
tar -C "$out" -czf "$tarball" kinora
cp "$tarball" "$out/kinora-linux-$arch.tar.gz"
cp "$here/install.sh" "$out/install.sh"
echo "Built $tarball ($(du -h "$tarball" | cut -f1))"
