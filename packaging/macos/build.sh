#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
root=$PWD
for tool in cargo rustc go; do
    command -v "$tool" >/dev/null || { echo "Missing $tool. See docs/building.md." >&2; exit 1; }
done
# The oldest macOS the app runs on. Everything in the bundle is checked against it below.
minimum_macos=15.0
export MACOSX_DEPLOYMENT_TARGET=$minimum_macos
# Qt and libmpv built for older macOS (Homebrew's only run on the newest).
packaging/macos/deps.sh
deps=$root/build/macos-deps
mpv_lib=$deps/mpv/lib
export QMAKE="$deps/Qt/6.12.1/macos/bin/qmake"
export RUSTFLAGS="${RUSTFLAGS:-} -L native=$mpv_lib -C link-arg=-Wl,-rpath,$mpv_lib"
export CXXFLAGS="${CXXFLAGS:-} -I$deps/mpv/include"
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$root/target}"
# Proc macros and build scripts run on this Mac: built for macOS 15 and stripped, newer macOS refuses
# to load them ("mis-aligned LINKEDIT string pool"), so they stay unstripped.
export CARGO_PROFILE_RELEASE_BUILD_OVERRIDE_STRIP=none
target="$(rustc --print host-tuple)"
cargo build --release --locked --target "$target" -p kinora

stage=$(mktemp -d "${TMPDIR:-/tmp}/kinora-macos.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/Kinora.app"
bin="$app/Contents/MacOS/Kinora"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$CARGO_TARGET_DIR/$target/release/kinora" "$bin"
cp assets/icons/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
cp packaging/macos/Info.plist "$app/Contents/Info.plist"
version=$("$bin" --version)
version=${version#Kinora }
plutil -replace CFBundleShortVersionString -string "$version" "$app/Contents/Info.plist"
# Pure Go (no cgo), like the Linux build: nothing in it is compiled for this Mac's newer macOS.
(cd helpers/torrent && CGO_ENABLED=0 go build -trimpath -o "$app/Contents/MacOS/kinora-torrent" .)

# macdeployqt prints "Cannot resolve rpath QtSvg" errors here; they are harmless, the QtSvg and
# self-containment checks below are what count.
"$(dirname "$QMAKE")/macdeployqt" "$app" -qmldir="$root/crates/kinora/qml" -libpath="$mpv_lib" -no-codesign
test -f "$app/Contents/Frameworks/QtSvg.framework/Versions/A/QtSvg"
# The official Qt's database drivers for ODBC, PostgreSQL and Mimer need those systems installed; the app uses none.
find "$app/Contents/PlugIns/sqldrivers" -type f ! -name 'libqsqlite.dylib' -delete 2>/dev/null || true
# Compress: ffmpeg (from deps.sh, which links it to the libav* in Frameworks) next to Kinora, where it is looked for.
cp "$deps/ffmpeg/ffmpeg" "$app/Contents/MacOS/ffmpeg"
# Some bundled dylibs still use @rpath for their own dependencies.
load_commands=$(otool -l "$bin")
if grep -F 'path @executable_path/../Frameworks ' <<<"$load_commands" >/dev/null; then
    if grep -F "path $mpv_lib " <<<"$load_commands" >/dev/null; then
        install_name_tool -delete_rpath "$mpv_lib" "$bin"
    fi
elif grep -F "path $mpv_lib " <<<"$load_commands" >/dev/null; then
    install_name_tool -rpath "$mpv_lib" '@executable_path/../Frameworks' "$bin"
else
    install_name_tool -add_rpath '@executable_path/../Frameworks' "$bin"
fi
# The build machine's Qt folder must not stay on the search path.
qt_lib=$(dirname "$QMAKE")/../lib
qt_lib=$(cd "$qt_lib" && pwd)
if otool -l "$bin" | grep -F "path $qt_lib " >/dev/null; then
    install_name_tool -delete_rpath "$qt_lib" "$bin"
fi
# Qt ships Intel and Apple Silicon code in one file; keep only this Mac's, which halves Qt's size.
arch=$(uname -m)
find "$app/Contents" -type f \( -perm -u+x -o -name '*.dylib' \) | while read -r f; do
    if lipo -archs "$f" 2>/dev/null | grep -q ' '; then
        lipo -thin "$arch" "$f" -output "$f.thin" && mv "$f.thin" "$f"
    fi
done
# The newest macOS any bundled file asks for; it must not be above minimum_macos.
minimum=$(find "$app/Contents" -type f -exec otool -l {} + 2>/dev/null |
    awk '$1 == "cmd" { cmd = $2 }
         $1 == "minos" && cmd == "LC_BUILD_VERSION" { print $2 }
         $1 == "version" && cmd == "LC_VERSION_MIN_MACOSX" { print $2 }' |
    sort -t. -k1,1n -k2,2n -k3,3n | tail -1 || true)
if [ "$(printf '%s\n%s\n' "$minimum" "$minimum_macos" | sort -t. -k1,1n -k2,2n -k3,3n | tail -1)" != "$minimum_macos" ]; then
    echo "A bundled file needs macOS $minimum, newer than $minimum_macos:" >&2
    find "$app/Contents" -type f -exec otool -l {} + 2>/dev/null | grep -B4 "minos $minimum" | grep -E '^/|:$' >&2 || true
    exit 1
fi
plutil -replace LSMinimumSystemVersion -string "$minimum_macos" "$app/Contents/Info.plist"
# The app must not depend on anything on this machine: every library has to be inside the bundle.
leaks=$(find "$app/Contents" -type f \( -perm -u+x -o -name '*.dylib' -o -name '*.so' \) -exec otool -L {} + 2>/dev/null |
    grep -E "^[[:space:]]+(/opt/homebrew|/usr/local|$root)/" | sort -u || true)
if [ -n "$leaks" ]; then
    echo "The bundle still links to libraries outside it:" >&2
    echo "$leaks" >&2
    exit 1
fi
codesign --force --deep --sign - "$app"
codesign --verify --deep --strict "$app"

mkdir -p dist
dmg="$root/dist/kinora-$version-macos-$(uname -m).dmg"
rm -f "$dmg"
dmg_dir=packaging/macos/dmg
if command -v uvx >/dev/null; then
    # A styled window (background, arrow, icon positions). dmgbuild writes the layout itself, so Finder is not scripted.
    uvx --quiet dmgbuild -s "$dmg_dir/settings.py" -D app="$app" -D dir="$dmg_dir" -D icon="$root/assets/icons/AppIcon.icns" Kinora "$dmg"
else
    echo "uv not found: building a plain disk image (install uv for the styled one)." >&2
    ln -s /Applications "$stage/Applications"
    hdiutil create -quiet -volname Kinora -srcfolder "$stage" -ov -format UDZO "$dmg"
fi
hdiutil verify -quiet "$dmg"
echo "Built $dmg"
