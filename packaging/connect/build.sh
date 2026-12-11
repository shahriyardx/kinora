#!/bin/sh
# Builds kinora-connect as one static Linux binary (musl): dist/kinora-connect-<arch>.
#   sh packaging/connect/build.sh            x86_64
#   sh packaging/connect/build.sh aarch64    ARM64 (under emulation: slow)
# Needs podman or docker. The binary runs on any Linux of that CPU; copy it to the server.
set -eu
arch=${1:-x86_64}
case $arch in
    x86_64) platform=linux/amd64 ;;
    aarch64) platform=linux/arm64 ;;
    *) echo "arch: x86_64 or aarch64" >&2; exit 2 ;;
esac
repo=$(cd "$(dirname "$0")/../.." && pwd)
engine=$(command -v podman || command -v docker) || {
    echo "Needs podman or docker." >&2
    exit 1
}
# rust:alpine targets musl and links statically by default.
"$engine" run --rm --platform "$platform" -v "$repo:/src" -v kinora-connect-cargo:/usr/local/cargo/registry -w /src \
    docker.io/library/rust:alpine sh -c "
        apk add --no-cache musl-dev >/dev/null &&
        cargo build --locked --release -p kinora-connect --target-dir target/connect-$arch \
            --config profile.release.strip=true --config profile.release.lto=true \
            --config profile.release.codegen-units=1 --config 'profile.release.panic=\"abort\"'
    "
mkdir -p "$repo/dist"
cp "$repo/target/connect-$arch/release/kinora-connect" "$repo/dist/kinora-connect-$arch"
ls -l "$repo/dist/kinora-connect-$arch"
