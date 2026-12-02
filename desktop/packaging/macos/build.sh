#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
root=$PWD
for tool in brew cargo rustc go; do
    command -v "$tool" >/dev/null || { echo "Missing $tool. See desktop/BUILD.md." >&2; exit 1; }
done
brew_prefix=$(brew --prefix)
export QMAKE="${QMAKE:-$brew_prefix/opt/qtbase/bin/qmake}"
export RUSTFLAGS="${RUSTFLAGS:-} -L native=$brew_prefix/lib"
export CXXFLAGS="${CXXFLAGS:-} -I$brew_prefix/include"
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$root/desktop/target}"
target="$(rustc --print host-tuple)"
(cd desktop && cargo build --release --locked --target "$target")

stage=$(mktemp -d "${TMPDIR:-/tmp}/kinora-macos.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/Kinora.app"
bin="$app/Contents/MacOS/Kinora"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$CARGO_TARGET_DIR/$target/release/kinora" "$bin"
cp assets/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
cp desktop/packaging/macos/Info.plist "$app/Contents/Info.plist"
version=$("$bin" --version)
version=${version#Kinora }
plutil -replace CFBundleShortVersionString -string "$version" "$app/Contents/Info.plist"
(cd helpers/torrent && go build -o "$app/Contents/MacOS/kinora-torrent" .)

# macdeployqt prints "Cannot resolve rpath QtSvg" errors here; they are harmless, the QtSvg and
# self-containment checks below are what count.
"$(dirname "$QMAKE")/macdeployqt" "$app" -qmldir="$root/desktop/qml" \
    -libpath="$brew_prefix/opt/qtsvg/lib" -no-codesign
test -f "$app/Contents/Frameworks/QtSvg.framework/Versions/A/QtSvg"
# Some bundled dylibs still use @rpath for their own dependencies.
load_commands=$(otool -l "$bin")
if grep -F 'path @executable_path/../Frameworks ' <<<"$load_commands" >/dev/null; then
    if grep -F "path $brew_prefix/lib " <<<"$load_commands" >/dev/null; then
        install_name_tool -delete_rpath "$brew_prefix/lib" "$bin"
    fi
elif grep -F "path $brew_prefix/lib " <<<"$load_commands" >/dev/null; then
    install_name_tool -rpath "$brew_prefix/lib" '@executable_path/../Frameworks' "$bin"
else
    install_name_tool -add_rpath '@executable_path/../Frameworks' "$bin"
fi
# The app inherits the deployment floor of its bundled Homebrew libraries.
minimum=$(find "$app/Contents" -type f -exec otool -l {} + 2>/dev/null |
    awk '$1 == "cmd" { cmd = $2 }
         $1 == "minos" && cmd == "LC_BUILD_VERSION" { print $2 }
         $1 == "version" && cmd == "LC_VERSION_MIN_MACOSX" { print $2 }' |
    sort -t. -k1,1n -k2,2n -k3,3n | tail -1 || true)
if [ -n "$minimum" ]; then
    plutil -replace LSMinimumSystemVersion -string "$minimum" "$app/Contents/Info.plist"
fi
# The app must not depend on this machine's Homebrew: every library has to be inside the bundle.
leaks=$(find "$app/Contents" -type f \( -perm -u+x -o -name '*.dylib' -o -name '*.so' \) -exec otool -L {} + 2>/dev/null |
    grep -E "^[[:space:]]+(/opt/homebrew|/usr/local|$brew_prefix)/" | sort -u || true)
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
dmg_dir=desktop/packaging/macos/dmg
if command -v uvx >/dev/null; then
    # A styled window (background, arrow, icon positions). dmgbuild writes the layout itself, so Finder is not scripted.
    uvx --quiet dmgbuild -s "$dmg_dir/settings.py" -D app="$app" -D dir="$dmg_dir" -D icon="$root/assets/AppIcon.icns" Kinora "$dmg"
else
    echo "uv not found: building a plain disk image (install uv for the styled one)." >&2
    ln -s /Applications "$stage/Applications"
    hdiutil create -quiet -volname Kinora -srcfolder "$stage" -ov -format UDZO "$dmg"
fi
hdiutil verify -quiet "$dmg"
echo "Built $dmg"
