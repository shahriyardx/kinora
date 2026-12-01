<p align="center">
  <img src="assets/lumen-hero.png" alt="Kinora: a beautiful, free video player for Mac">
</p>

<p align="center">
  <a href="https://github.com/shahriyardx/kinora/releases/latest"><img src="https://img.shields.io/github/v/release/shahriyardx/kinora?label=release" alt="Latest release"></a>
  <a href="https://github.com/shahriyardx/kinora/actions/workflows/ci.yml"><img src="https://github.com/shahriyardx/kinora/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-blue" alt="macOS 26+">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-green" alt="GPL-3.0"></a>
</p>

<p align="center">
  <a href="https://github.com/shahriyardx/kinora/releases/latest"><b>Download</b></a>
  &nbsp;·&nbsp; macOS 26 or later &nbsp;·&nbsp; Apple Silicon &nbsp;·&nbsp; GPL-3.0
</p>

---

Kinora is a video player built for macOS with a modern Liquid Glass interface. It opens MKV, MP4, AVI, MOV, WebM, HEVC, AV1 and almost anything else, with no codec packs and no cluttered menus.

## Highlights

**Plays anything**
- Almost every video and audio format, with hardware decoding and HDR support
- External, embedded and online-searched subtitles, multiple audio tracks, chapters
- Speed from 0.25x to 4x, volume up to 200%, frame stepping, screenshots
- Picture and sound adjustments: brightness, contrast, saturation, equalizer presets, loudness leveling
- Hover the timeline for a preview picture. Mini player floats in a corner. Music files get their own view

**A library that builds itself**
- Drop in files or whole folders. Kinora finds the title, poster, backdrop, plot, cast and episode names for you
- Movies and series are sorted and grouped by season
- Works offline. Everything is saved on your Mac after the first lookup
- Wrong match? "Fix Match" lets you pick the right title
- **Watched folders**: point Kinora at a folder (or an external drive) and new movies and episodes appear on their own. Set it up in Settings → Library, or choose "Watch Folder" when you add a folder

**Discover and wishlist**
- Browse trending movies and series, or search TMDB
- Save what you want to watch later. The wishlist works offline and shows what you already own

**Streams, links and torrents**
- **Open URL** (`⌘U`): direct links, HLS, and YouTube and many other sites (needs [yt-dlp](https://github.com/yt-dlp/yt-dlp): `brew install yt-dlp`)
- **M3U playlists** for live TV and channel lists, with groups, logos and search
- **Magnet links and .torrent files** start playing while they download
- An **Up Next** queue for episodes, playlists and torrent files

**Picks up where you left off**
- Continue Watching row on the home screen
- Resumes automatically, with a Start Over button if you want to restart
- Watched marks and automatic next episode

**Made for the Mac**
- Floating glass controls that hide while you watch, subtitles that move out of the way
- Media keys and the Control Center Now Playing widget
- A real right-click menu, keyboard and scroll-wheel controls, and keys you can rebind
- Keeps your display awake while playing
- Plugins: add features with mpv scripts (see [PLUGINS.md](PLUGINS.md))
- Detailed settings for playback, video, audio, subtitles, library and more

## Install

1. Download `Kinora-x.y.z-macos-arm64.dmg` from the [latest release](https://github.com/shahriyardx/kinora/releases/latest).
2. Open the disk image and drag **Kinora** onto the Applications folder.
3. The first time, right-click Kinora and choose **Open**. macOS asks because the app is not yet notarized by Apple.

If macOS still refuses, run this once in Terminal:

```sh
xattr -dr com.apple.quarantine /Applications/Kinora.app
```

Intel Macs are not supported yet.

## Get posters and details (free)

The player works without any setup. For posters, plot summaries and cast, add a free TMDB key:

1. Create a free account at [themoviedb.org](https://www.themoviedb.org).
2. Open **Settings → API** on their site and copy your API key.
3. In Kinora, open **Settings** (`⌘,`), go to **Library**, and paste it in.

Your key stays on your Mac.

## Torrents and legal use

Kinora is a player. It does not provide, host or search for any content. Only stream and download material you have the right to use.
Downloaded torrent data is stored in a cache folder and deleted when you stop playing, unless you turn on **Settings → Advanced → Keep downloaded torrent files**.

## Online subtitles (optional)

Search for subtitles from the player's subtitle menu. This uses [OpenSubtitles](https://www.opensubtitles.com): create a free account and an API key, then enter them in **Settings → Subtitles**.

## Keyboard shortcuts

| Key | Action |
| --- | --- |
| `Space` | Play / pause |
| `←` `→` | Skip back / forward (hold `Shift` for a longer skip) |
| `↑` `↓` | Volume |
| `F` | Fullscreen |
| `M` | Mute |
| `N` | Next episode |
| `[` `]` | Slower / faster |
| `.` | Step one frame |
| `S` | Screenshot (saved to Pictures/Kinora) |
| `P` | Show Up Next |
| `Esc` | Back to library |

You can change every key in **Settings → Shortcuts**.

## Questions

**Where is my data stored?** Library and posters are in `~/Library/Application Support/Kinora`. Screenshots go to `~/Pictures/Kinora`. Nothing is uploaded anywhere except title lookups to TMDB.

**Does it change or move my files?** No. Kinora only reads your videos.

**How do I reset everything?** Settings → Library has Clear images and Clear watch history, and Settings → Advanced has Reset All.

**Found a bug or want a feature?** [Open an issue](https://github.com/shahriyardx/kinora/issues).

Want to help build Kinora? See [CONTRIBUTING.md](CONTRIBUTING.md).

## Credits and license

Kinora is free software under the [GPL-3.0](LICENSE). Playback is powered by [mpv](https://mpv.io) and FFmpeg.

This product uses the TMDB API but is not endorsed or certified by TMDB.
