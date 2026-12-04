#!/usr/bin/env python3
"""Builds the plugin store into dist/plugins: one zip per plugin folder here (with a plugin.json) and
index.json, the catalogue Kinora reads. Community plugins listed in community.json are added as they
are, after checking that their zip downloads and matches its sha256.

    python3 plugins/build-store.py [--skip-community-check] [--previous old-index.json]

With --previous (the index now published), a plugin whose zip changed but whose version did not is an
error: its zip name would stay the same, so the published file would change under an older index.

.github/workflows/plugins.yml runs it and uploads dist/plugins to the `plugins` release.
"""

import hashlib
import json
import pathlib
import sys
import urllib.request
import zipfile

ROOT = pathlib.Path(__file__).resolve().parent
OUT = ROOT.parent / "dist" / "plugins"
DOWNLOADS = "https://github.com/shahriyardx/kinora/releases/download/plugins/"
HOMEPAGE = "https://github.com/shahriyardx/kinora/tree/main/plugins/"
FIELDS = ["name", "title", "version", "author", "description", "homepage", "url", "sha256"]


def sha256(data):
    return hashlib.sha256(data).hexdigest()


def official():
    for folder in sorted(p for p in ROOT.iterdir() if (p / "plugin.json").is_file()):
        meta = json.loads((folder / "plugin.json").read_text())
        name, version = folder.name, meta.get("version", "")
        for key in ["title", "version", "author", "description"]:
            if not meta.get(key):
                sys.exit(f"{name}/plugin.json: '{key}' is missing")
        if not any((folder / m).is_file() for m in ["main.lua", "main.js"]):
            sys.exit(f"{name}: no main.lua or main.js")
        # The version is in the file name, so a new release never replaces a file an older index points to.
        zip_path = OUT / f"{name}-{version}.zip"
        with zipfile.ZipFile(zip_path, "w", zipfile.ZIP_DEFLATED) as z:
            for f in sorted(folder.rglob("*")):
                if f.is_file() and not f.name.startswith("."):
                    # A fixed date and mode: the same files always give the same zip and sha256.
                    info = zipfile.ZipInfo(f"{name}/{f.relative_to(folder).as_posix()}", (1980, 1, 1, 0, 0, 0))
                    info.external_attr = 0o644 << 16
                    z.writestr(info, f.read_bytes(), zipfile.ZIP_DEFLATED)
        yield {
            "name": name,
            "title": meta["title"],
            "version": version,
            "author": meta["author"],
            "description": meta["description"],
            "homepage": HOMEPAGE + name,
            "url": DOWNLOADS + zip_path.name,
            "sha256": sha256(zip_path.read_bytes()),
        }


def community(check):
    for entry in json.loads((ROOT / "community.json").read_text())["plugins"]:
        missing = [k for k in FIELDS if not entry.get(k)]
        if missing:
            sys.exit(f"community.json: {entry.get('name', '?')} is missing {', '.join(missing)}")
        if check:
            with urllib.request.urlopen(entry["url"]) as r:
                got = sha256(r.read())
            if got != entry["sha256"].lower():
                sys.exit(f"community.json: {entry['name']} zip has sha256 {got}, not {entry['sha256']}")
        yield {k: entry[k] for k in FIELDS}


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    for old in OUT.iterdir():
        old.unlink()
    plugins = list(official()) + list(community("--skip-community-check" not in sys.argv))
    names = [p["name"] for p in plugins]
    if len(names) != len(set(names)):
        sys.exit("two plugins have the same name")
    if "--previous" in sys.argv:
        old = json.loads(pathlib.Path(sys.argv[sys.argv.index("--previous") + 1]).read_text())["plugins"]
        before = {(p["name"], p["version"]): p["sha256"] for p in old}
        for p in plugins:
            sha = before.get((p["name"], p["version"]))
            if sha and sha != p["sha256"]:
                sys.exit(f"{p['name']} changed: raise its version in plugin.json (still {p['version']})")
    (OUT / "index.json").write_text(json.dumps({"plugins": plugins}, indent=2) + "\n")
    print(f"{len(plugins)} plugins in {OUT}")


main()
