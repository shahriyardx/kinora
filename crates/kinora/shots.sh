#!/bin/sh
# Screenshots of the main pages in every style (qml/styles/README.md, "Checks").
# Runs Kinora on a hidden Xvfb screen with temporary folders and no session bus, so nothing opens
# on the desktop and the running Kinora (single-instance socket, media keys) is not touched.
# Uses a copy of the library and its images. Needs Xvfb, ImageMagick (import) and ffmpeg.
# Usage, from the repository root after `cargo build -p kinora --release`:
#   sh crates/kinora/shots.sh [folder] [style,style…]
# SHOTS_DISPLAY picks the hidden screen number (default 87), so several runs can go at once.
set -eu
out=$(realpath -m "${1:-target/style-shots}")
looks=${2:-ambient,cinema,glass,compact,soft,bold,terminal,magazine,swiss,catppuccin}
bin=$(realpath "${KINORA_BIN:-target/release/kinora}")
disp=${SHOTS_DISPLAY:-87}
tmp=$(mktemp -d)
xvfb=
trap '[ -n "$xvfb" ] && kill "$xvfb" 2>/dev/null; rm -rf "$tmp"' EXIT
mkdir -p "$out" "$tmp/data/kinora" "$tmp/config" "$tmp/cache" "$tmp/run"
chmod 700 "$tmp/run"
src="$HOME/.local/share/kinora"
for f in library.json streams.json wishlist.json images; do
    if [ -e "$src/$f" ]; then cp -r "$src/$f" "$tmp/data/kinora/"; fi
done
ffmpeg -loglevel error -y -f lavfi -i testsrc2=size=1280x720:rate=24 -t 30 -pix_fmt yuv420p "$tmp/clip.mp4"

Xvfb ":$disp" -screen 0 1280x760x24 -nolisten tcp &
xvfb=$!
sleep 1
# QT_FORCE_STDERR_LOGGING: when stderr is a pipe Qt logs to the journal, and the "shot" lines are needed here.
env -u WAYLAND_DISPLAY DISPLAY=":$disp" QT_QPA_PLATFORM=xcb QT_FORCE_STDERR_LOGGING=1 \
    XDG_DATA_HOME="$tmp/data" XDG_CONFIG_HOME="$tmp/config" XDG_CACHE_HOME="$tmp/cache" XDG_RUNTIME_DIR="$tmp/run" \
    DBUS_SESSION_BUS_ADDRESS="unix:path=$tmp/run/no-bus" \
    timeout 600 "$bin" --shots="$tmp/clip.mp4" --shot-styles="$looks" 2>&1 |
while IFS= read -r line; do
    case $line in
        *"shot "*) name=${line##*shot }; import -display ":$disp" -window root "$out/$name.png" ;;
        *qml*|*QML*|*rror*) echo "$line" ;;
    esac
done

{
    echo '<!doctype html><meta charset="utf-8"><title>Kinora styles</title>'
    echo '<style>body{background:#202020;color:#eee;font:14px sans-serif;margin:24px}img{width:420px;margin:4px;border:1px solid #444}</style>'
    for t in $(echo "$looks" | tr , ' '); do
        echo "<h2>$t</h2>"
        for p in home movies series videos title streams downloads settings player; do
            echo "<img src=\"$t-$p.png\" title=\"$t-$p\">"
        done
    done
} > "$out/index.html"
echo "$(ls "$out"/*.png | wc -l) screenshots in $out/index.html"
