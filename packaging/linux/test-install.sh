#!/bin/sh
# Installs a built tarball into a throwaway HOME, checks the files and that
# `kinora --version` runs, uninstalls, and checks everything is gone. Then,
# when podman or docker is installed, does the same on Fedora and Ubuntu.
# Usage: sh test-install.sh dist/kinora-<version>-linux-x86_64.tar.gz
set -eu

tarball=$1
here=$(cd "$(dirname "$0")" && pwd)
home=$(mktemp -d)
trap 'rm -rf "$home"' EXIT
share=$home/.local/share
files="$share/kinora/app/bin/kinora $share/kinora/app/bin/kinora-torrent $home/.local/bin/kinora
$share/applications/kinora.desktop $share/icons/hicolor/512x512/apps/kinora.png"

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

# XDG_* unset so the defaults under the fake HOME are used.
run() { env -u XDG_DATA_HOME -u XDG_CONFIG_HOME -u XDG_CACHE_HOME HOME="$home" "$@"; }

check_here() {
run sh "$here/install.sh" --from "$tarball"
for f in $files; do
    [ -e "$f" ] || fail "missing $f"
done
grep -q "^Exec=\"$home/.local/bin/kinora\" %U" "$share/applications/kinora.desktop" || fail "Exec line not rewritten"
version=$(run "$home/.local/bin/kinora" --version) || fail "kinora --version did not run"
echo "$version" | grep -q '^Kinora [0-9]' || fail "unexpected --version output: $version"

# User data must survive an uninstall.
mkdir -p "$share/kinora"
echo '{}' >"$share/kinora/settings.json"
run sh "$here/install.sh" --uninstall
for f in $files; do
    if [ -e "$f" ] || [ -L "$f" ]; then fail "still there after uninstall: $f"; fi
done
[ ! -e "$share/kinora/app" ] || fail "app folder still there"
[ -f "$share/kinora/settings.json" ] || fail "uninstall removed user data"
if [ -f "$home/.config/mimeapps.list" ] && grep -q kinora "$home/.config/mimeapps.list"; then
    fail "mimeapps.list still mentions kinora"
fi
echo "OK: $version installs, runs --version and uninstalls cleanly"
}
# A tarball for another CPU (ARM64 on an x86_64 PC) cannot run here: only the containers check it
# (they run the tarball's CPU, and mount it under a name without one).
case "${KINORA_IN_CONTAINER:+any}$(basename "$tarball")" in
any* | *"$(uname -m)"*) check_here ;;
*) echo "Skipped this computer: the tarball is not for $(uname -m)." ;;
esac

[ -z "${KINORA_IN_CONTAINER:-}" ] || exit 0
engine=$(command -v podman || command -v docker) || {
    echo "No podman or docker: skipped the Fedora and Ubuntu checks."
    exit 0
}
tarball=$(cd "$(dirname "$tarball")" && pwd)/$(basename "$tarball")
# The image for the tarball's CPU: a local image of the other CPU (left by an ARM64 build) cannot run it.
case "$tarball" in *aarch64*) platform=linux/arm64 ;; *) platform=linux/amd64 ;; esac
# Container images are not desktops: first add the libraries the tarball
# expects from the host (see host_lib in build-tarball.sh), as any desktop has.
in_container() { # image, install command
    echo "== $1"
    "$engine" run --rm --pull=newer --platform "$platform" -e KINORA_IN_CONTAINER=1 -v "$here:/pkg:ro" -v "$tarball:/kinora.tar.gz:ro" \
        "$1" sh -c "$2 >/dev/null 2>&1 && sh /pkg/test-install.sh /kinora.tar.gz"
}
in_container docker.io/library/fedora:latest "dnf install -y -q tar gzip findutils \
    mesa-libGL mesa-libEGL libX11 libX11-xcb libXext libxcb libwayland-client libwayland-cursor \
    libwayland-egl alsa-lib fontconfig harfbuzz vulkan-loader pipewire-libs libva libvdpau"
ubuntu_libs="libgl1 libegl1 libx11-6 libx11-xcb1 libxext6 libwayland-client0 libwayland-cursor0 \
    libwayland-egl1 libasound2t64 libfontconfig1 libharfbuzz0b libpipewire-0.3-0t64 \
    libva2 libva-drm2 libva-x11-2 libva-wayland2 libvdpau1 libp11-kit0 libusb-1.0-0 libxcb-render0 \
    libxcb-shape0 libxcb-xkb1 libvulkan1"
in_container docker.io/library/ubuntu:latest "apt-get update -qq && apt-get install -y -qq $ubuntu_libs"
# The oldest bases the Debian 12 build targets (glibc 2.36 and 2.39).
in_container docker.io/library/ubuntu:24.04 "apt-get update -qq && apt-get install -y -qq $ubuntu_libs"
# ARM64 needs glibc 2.39+ (Qt's ARM64 build, see build-tarball.sh): Debian 12 is too old for it.
[ "$platform" = linux/arm64 ] || in_container docker.io/library/debian:12 "apt-get update -qq && apt-get install -y -qq \
    $(echo "$ubuntu_libs" | sed 's/t64//g')"
