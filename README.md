<p align="center">
  <img src="assets/lumen-hero.png" alt="Kinora: a free video player for Mac, Windows and Linux">
</p>

<p align="center">
  <a href="https://github.com/shahriyardx/kinora/releases/latest"><b>Download</b></a>
  &nbsp;·&nbsp; Mac · Windows · Linux &nbsp;·&nbsp; Free and open source (GPL-3.0)
</p>

---

Kinora plays almost any video (MKV, MP4, AVI, HEVC, AV1 and more) and turns your folders into a
library with posters, plots and episode names. It also plays links, live TV playlists and torrents.

## Install

**Windows:** download `kinora-…-windows-x64-setup.exe` from the
[latest release](https://github.com/shahriyardx/kinora/releases/latest) and run it. If Windows says
"Windows protected your PC", click **More info**, then **Run anyway** (the setup is not signed yet).

**Linux** (any x86_64 distro from 2023 on: Debian 12, Ubuntu 24.04, Fedora, Arch, …), no root needed:

```sh
curl -fsSL https://github.com/shahriyardx/kinora/releases/latest/download/install.sh | sh
```

Remove it with the same line plus `-s -- --uninstall`.

**Mac** (macOS 27.2 or newer, Apple Silicon): download the `.dmg` from the
[latest release](https://github.com/shahriyardx/kinora/releases/latest) and drag Kinora to
Applications. The first time, right-click Kinora and choose **Open**.

Kinora tells you when a new version is out.

## Posters and details

Kinora works without setup. For posters, plots and cast, get a free API key at
[themoviedb.org](https://www.themoviedb.org) (Settings → API) and paste it into Kinora's
**Settings → Library**.

## Good to know

- **YouTube and other sites** need [yt-dlp](https://github.com/yt-dlp/yt-dlp) installed
  (`winget install yt-dlp.yt-dlp`, `brew install yt-dlp`, or your Linux package manager).
- **Online subtitles** need a free [OpenSubtitles](https://www.opensubtitles.com) key in
  **Settings → Subtitles**.
- **Keyboard shortcuts:** see and change them in **Settings → Shortcuts** (on Windows and Linux,
  press `?` for a quick list).
- **Your files** are only read, never changed. Nothing is uploaded except title lookups to TMDB.
- **Torrents:** Kinora is a player. It does not provide or search for content. Only play what you
  have the right to use.

## Help and contributing

[Open an issue](https://github.com/shahriyardx/kinora/issues) for bugs and ideas. To build the apps,
see [CONTRIBUTING.md](CONTRIBUTING.md) (Mac) and [desktop/BUILD.md](desktop/BUILD.md) (Windows and
Linux). Plugins: [PLUGINS.md](PLUGINS.md).

Kinora is free software under the [GPL-3.0](LICENSE). Playback by [mpv](https://mpv.io) and FFmpeg.
This product uses the TMDB API but is not endorsed or certified by TMDB.
