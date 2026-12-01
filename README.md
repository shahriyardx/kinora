<p align="center">
  <img src="assets/lumen-banner.png" alt="Lumen: a beautiful, free video player for Mac">
</p>

<p align="center">
  <a href="https://github.com/shahriyardx/lumen/releases/latest"><img src="https://img.shields.io/github/v/release/shahriyardx/lumen?label=release" alt="Latest release"></a>
  <a href="https://github.com/shahriyardx/lumen/actions/workflows/ci.yml"><img src="https://github.com/shahriyardx/lumen/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-blue" alt="macOS 26+">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-green" alt="GPL-3.0"></a>
</p>

<p align="center">
  <a href="https://github.com/shahriyardx/lumen/releases/latest"><b>Download</b></a>
  &nbsp;·&nbsp; macOS 26 or later &nbsp;·&nbsp; Apple Silicon &nbsp;·&nbsp; GPL-3.0
</p>

---

Lumen is a video player built for macOS with a modern Liquid Glass interface. It opens MKV, MP4, AVI, MOV, WebM, HEVC, AV1 and almost anything else, with no codec packs and no cluttered menus.

## Highlights

**Plays anything**
- Almost every video and audio format, with hardware decoding and HDR support
- External and embedded subtitles, multiple audio tracks, chapters
- Speed from 0.25x to 4x, volume up to 200%, frame stepping, screenshots

**A library that builds itself**
- Drop in files or whole folders. Lumen finds the title, poster, backdrop, plot, cast and episode names for you
- Movies and series are sorted and grouped by season
- Works offline. Everything is saved on your Mac after the first lookup
- Wrong match? "Fix Match" lets you pick the right title

**Picks up where you left off**
- Continue Watching row on the home screen
- Resumes automatically, with a Start Over button if you want to restart
- Watched marks and automatic next episode

**Designed to stay out of the way**
- Floating glass controls that hide while you watch
- Subtitles move up so the controls never cover them
- A real right-click menu, and keyboard and scroll-wheel controls
- Keeps your display awake while playing
- Detailed settings for playback, video, audio, subtitles, library and more

## Install

1. Download `Lumen-x.y.z-macos-arm64.dmg` from the [latest release](https://github.com/shahriyardx/lumen/releases/latest).
2. Open the disk image and drag **Lumen** onto the Applications folder.
3. The first time, right-click Lumen and choose **Open**. macOS asks because the app is not yet notarized by Apple.

If macOS still refuses, run this once in Terminal:

```sh
xattr -dr com.apple.quarantine /Applications/Lumen.app
```

Intel Macs are not supported yet.

## Get posters and details (free)

The player works without any setup. For posters, plot summaries and cast, add a free TMDB key:

1. Create a free account at [themoviedb.org](https://www.themoviedb.org).
2. Open **Settings → API** on their site and copy your API key.
3. In Lumen, open **Settings** (`⌘,`), go to **Library**, and paste it in.

Your key stays on your Mac.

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
| `S` | Screenshot (saved to Pictures/Lumen) |
| `Esc` | Back to library |

The full list is in **Settings → Shortcuts**.

## Questions

**Where is my data stored?** Library and posters are in `~/Library/Application Support/Lumen`. Screenshots go to `~/Pictures/Lumen`. Nothing is uploaded anywhere except title lookups to TMDB.

**Does it change or move my files?** No. Lumen only reads your videos.

**How do I reset everything?** Settings → Library has Clear images and Clear watch history, and Settings → Advanced has Reset All.

**Found a bug or want a feature?** [Open an issue](https://github.com/shahriyardx/lumen/issues).

Want to help build Lumen? See [CONTRIBUTING.md](CONTRIBUTING.md).

## Credits and license

Lumen is free software under the [GPL-3.0](LICENSE). Playback is powered by [mpv](https://mpv.io) and FFmpeg.

This product uses the TMDB API but is not endorsed or certified by TMDB.
