<p align="center">
  <img src="assets/marketing/kinora-hero.webp" alt="Kinora: a beautiful, free video player for Mac, Windows and Linux">
</p>

<p align="center">
  <b><a href="https://github.com/shahriyardx/kinora/releases/latest">Download</a></b>
  &nbsp;·&nbsp; Mac &nbsp;·&nbsp; Windows &nbsp;·&nbsp; Linux &nbsp;·&nbsp; Free and open source
</p>

---

Kinora plays almost any video and turns your folders into a library with posters, plots and episode names.

- **Plays everything.** MKV, MP4, AVI, HEVC, AV1 and more, with subtitles and every audio track.
- **A library that looks after itself.** Drop in a folder. New files are picked up, and it all works offline. Films get posters; recordings and downloads get frame thumbnails.
- **Links, live TV and torrents.** YouTube and other sites, M3U playlists, magnet links.
- **Your library on your other computers.** Turn on **Settings → Sharing** and watch it from another computer on the same home network. Nothing is copied.
- **Small things done right.** Skip Intro, resume where you stopped, picture and sound adjustments, rebindable keys.

<p align="center">
  <img src="assets/marketing/player.webp" width="49%" alt="Playing a film">
  <img src="assets/marketing/library.webp" width="49%" alt="The library">
</p>

## Watch from your other computers

Films on the desktop, but you are on the laptop? Kinora streams them over your home network.

1. On the computer with the films: **Settings → Sharing** → turn on **Let my devices watch this library**.
2. On the other computer: **Settings → Sharing** → **Connect**. Both screens show the same 6-digit code; confirm it on both.
3. Its films and series join your library, marked with the device's name. Press play: nothing is copied, and you can finish on either computer.

Only devices you allowed can see your library, and everything between them is encrypted. With sharing on, closing the window keeps Kinora in the system tray.

### Away from home

Kinora can also reach your devices over the internet. A small server you host, **kinora-connect**, only introduces the devices to each other; the video goes straight from one device to the other.

1. Host the server: build it with `sh packaging/connect/build.sh` (one static Linux binary, about 2 MB RAM), copy it to a server, run it (`packaging/connect/kinora-connect.service` is a systemd unit) and open UDP port 47823. It prints the text to paste into Kinora.
2. On both devices: **Settings → Sharing → Over the internet** → turn on **Connect over the internet** and paste the server's text.
3. Devices already paired at home now also find each other away from home. To pair from far away: **Get a code** on the computer with the films, and type it under **Have a code?** on the other one.

Some networks (for example two strict mobile networks) cannot connect directly; Kinora then says so.

## Install

| | |
| --- | --- |
| **Mac** (macOS 15+, Apple Silicon) | Download the `.dmg` and drag Kinora to Applications. The first time, right-click it and choose **Open**. |
| **Windows** | Run `kinora-…-windows-x64-setup.exe`. If Windows warns you, choose **More info**, then **Run anyway**. |
| **Linux** (x86_64; ARM64 with Ubuntu 24.04, Fedora 40 or newer) | `curl -fsSL https://github.com/shahriyardx/kinora/releases/latest/download/install.sh \| sh` |

Get the files from the [latest release](https://github.com/shahriyardx/kinora/releases/latest). Kinora tells you when a new version is out.

## Posters and details

Add a free [TMDB](https://www.themoviedb.org) key in **Settings → Library**. Online subtitles need a free [OpenSubtitles](https://www.opensubtitles.com) key in **Settings → Subtitles**, and YouTube needs [yt-dlp](https://github.com/yt-dlp/yt-dlp).

Your files are only read, never changed. Nothing is uploaded except title lookups. Kinora is a player: it does not provide or search for content, so only play what you have the right to use.

## Contribute

Bugs and ideas: [open an issue](https://github.com/shahriyardx/kinora/issues). To build it, read [CONTRIBUTING.md](CONTRIBUTING.md) and [docs/building.md](docs/building.md). Plugins: [docs/plugins.md](docs/plugins.md).

GPL-3.0. Playback by [mpv](https://mpv.io). This product uses the TMDB API but is not endorsed or certified by TMDB.
