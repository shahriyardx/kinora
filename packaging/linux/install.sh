#!/bin/sh
# Installs Kinora for the current user, no root needed:
#   curl -fsSL https://github.com/shahriyardx/kinora/releases/latest/download/install.sh | sh
#   sh install.sh --from <folder or .tar.gz>   (a local build)
#   sh install.sh --uninstall                   (keeps your library and settings)
set -eu

data=${XDG_DATA_HOME:-$HOME/.local/share}
app=$data/kinora/app
bin=$HOME/.local/bin
desktop_file=$data/applications/kinora.desktop
icon=$data/icons/hicolor/512x512/apps/kinora.png
mimeapps=${XDG_CONFIG_HOME:-$HOME/.config}/mimeapps.list

die() {
    echo "kinora: $*" >&2
    exit 1
}
have() { command -v "$1" >/dev/null 2>&1; }

refresh_caches() {
    if have update-desktop-database; then update-desktop-database -q "$data/applications" 2>/dev/null || true; fi
    if have gtk-update-icon-cache; then gtk-update-icon-cache -q -t "$data/icons/hicolor" 2>/dev/null || true; fi
}

uninstall() {
    rm -rf "$app"
    if [ -L "$bin/kinora" ]; then rm -f "$bin/kinora"; fi
    rm -f "$desktop_file" "$icon"
    # xdg-mime cannot unset a default, so drop our entries from mimeapps.list.
    if [ -f "$mimeapps" ]; then
        sed -e '/=kinora\.desktop;*$/d' -e 's/kinora\.desktop;//g' "$mimeapps" >"$mimeapps.kinora-tmp"
        mv "$mimeapps.kinora-tmp" "$mimeapps"
    fi
    refresh_caches
    rmdir "$data/kinora" 2>/dev/null || true
    echo "Kinora removed. Your library and settings are still in $data/kinora"
    echo "and the cache in ${XDG_CACHE_HOME:-$HOME/.cache}/kinora; delete them to remove everything."
}

from=
case ${1:-} in
--uninstall)
    uninstall
    exit 0
    ;;
--from)
    [ $# -ge 2 ] || die "--from needs a folder or a .tar.gz"
    from=$2
    ;;
-h | --help)
    sed -n '2,5p' "$0" 2>/dev/null | sed 's/^# \{0,1\}//'
    exit 0
    ;;
"") ;;
*) die "unknown option: $1 (use --from <path>, --uninstall or --help)" ;;
esac

# 1. Machine and tools.
case $(uname -m) in
x86_64) arch=x86_64 ;;
aarch64 | arm64) arch=aarch64 ;;
*) die "Kinora for Linux is built for x86_64 and aarch64 (ARM64); this machine is $(uname -m)." ;;
esac
url=https://github.com/shahriyardx/kinora/releases/latest/download/kinora-linux-$arch.tar.gz
have tar || die "tar is needed; install it with your package manager."

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# 2. Get the app: --from, the folder this script was unpacked with, or GitHub.
# Only when this script was run as a file (from an unpacked tarball): with
# `curl ... | sh`, $0 is "sh" and its folder would be whatever directory the
# user happens to be in, which must never be trusted as the app to install.
case $0 in
*/install.sh | install.sh)
    self=$(dirname "$0")
    if [ -z "$from" ] && [ -f "$0" ] && [ -x "$self/bin/kinora" ]; then
        from=$self
    fi
    ;;
esac
if [ -z "$from" ]; then
    echo "Downloading Kinora..."
    if have curl; then
        curl -fL --progress-bar -o "$tmp/kinora.tar.gz" "$url" || die "download failed: $url"
    elif have wget; then
        wget -q --show-progress -O "$tmp/kinora.tar.gz" "$url" || die "download failed: $url"
    else
        die "curl or wget is needed; install one with your package manager."
    fi
    from=$tmp/kinora.tar.gz
fi
if [ -f "$from" ]; then
    tar -xzf "$from" -C "$tmp" || die "could not unpack $from"
    from=$tmp
fi
if [ -x "$from/kinora/bin/kinora" ]; then from=$from/kinora; fi
[ -x "$from/bin/kinora" ] || die "$from does not contain a Kinora build (bin/kinora)."

# 3. Replace any older install.
rm -rf "$app"
mkdir -p "$data/kinora"
cp -R "$from" "$app"

# 4. Command-line link.
mkdir -p "$bin"
ln -sf "$app/kinora" "$bin/kinora"

# 5. App menu entry and icon. Exec gets the full path because app launchers
# often do not have ~/.local/bin on their PATH.
mkdir -p "$(dirname "$desktop_file")" "$(dirname "$icon")"
sed "s|^Exec=kinora |Exec=\"$bin/kinora\" |" "$app/kinora.desktop" >"$desktop_file"
cp "$app/kinora.png" "$icon"

# 6. File types come from the desktop file (Kinora shows up in "Open with" and
# keeps your current video player). Torrents and magnet links open in Kinora.
if have xdg-mime; then
    # xdg-mime fails silently when the config folder does not exist yet.
    mkdir -p "$(dirname "$mimeapps")"
    xdg-mime default kinora.desktop x-scheme-handler/magnet application/x-bittorrent 2>/dev/null ||
        echo "kinora: could not make Kinora the handler for magnet links and .torrent files." >&2
fi
refresh_caches

# 7. Done. Running --version also proves the bundled libraries load here.
if version=$("$app/kinora" --version 2>/dev/null); then
    echo "$version installed. Run \`kinora\` or open it from your app menu."
else
    echo "Kinora is installed but does not start on this system. Run" >&2
    echo "  $app/kinora --version" >&2
    echo "to see which library is missing, and install it with your package manager." >&2
fi
case ":$PATH:" in
*":$bin:"*) ;;
*) echo "Note: $bin is not on your PATH. Add it to run \`kinora\` from a terminal." ;;
esac
