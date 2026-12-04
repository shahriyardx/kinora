#!/bin/sh
# Writes dist/latest.json from the GitHub release's own asset list (names, sizes, SHA-256 digests)
# and uploads it to that release. Kinora's update check reads it from
# releases/latest/download/latest.json, which GitHub does not rate-limit like its API.
# Run it after every upload of release files (Linux, Windows or the Mac DMG):
#   sh packaging/release-manifest.sh 0.0.9
set -eu
version=$1
here=$(cd "$(dirname "$0")" && pwd)
out=$here/../dist/latest.json
mkdir -p "$(dirname "$out")"
gh api "repos/shahriyardx/kinora/releases/tags/v$version" --jq '{
  tag: .tag_name,
  assets: [.assets[] | select(.name != "latest.json")
    | {name, size, sha256: ((.digest // "") | ltrimstr("sha256:"))}]
}' >"$out"
gh release upload "v$version" "$out" --clobber
echo "Uploaded latest.json for v$version"
