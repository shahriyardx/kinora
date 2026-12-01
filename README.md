# Lumen

A free, open source video player for macOS with a Liquid Glass interface. Plays almost any format (MKV, MP4, AVI, MOV, WebM, HEVC, AV1, ...) through [libmpv](https://mpv.io), and builds a poster library of your movies and series automatically from [TMDB](https://www.themoviedb.org).

## Features

- Plays practically any video and audio format, with VideoToolbox hardware decoding and HDR tone mapping
- Library of movies and series. Drop files or folders in; titles, posters, backdrops, plot, cast and episode info are filled in from TMDB
- Works offline: metadata and images are saved on your Mac after the first lookup, and missing ones load when you reconnect
- Continue Watching, automatic resume with a Start Over button, watched marks, auto-play of the next episode
- Floating Liquid Glass controls that auto-hide, with chapters, subtitle and audio track menus, subtitle files, sync delay, speed 0.25x to 4x, volume to 200%, frame step and screenshots
- A right-click player menu (skip, speed, tracks, aspect ratio, rotate, deinterlace, loop, A-B loop, always on top)
- Preferences for playback, video, audio, subtitles (font, size, colors, outline), library and advanced mpv options
- Keeps the display awake while playing, drag the window by the video, scroll to change volume or skip
- "Fix Match" when TMDB picks the wrong title

Keys: `Space` pause, `←/→` skip (Shift for the long step), `↑/↓` volume, `F` fullscreen, `M` mute, `N` next episode, `[` `]` speed, `.` frame step, `S` screenshot, `Esc` back. All of them are listed in Settings → Shortcuts.

## Install

Build from source (macOS 26 or later, Xcode 26 or later):

```sh
brew install mpv dylibbundler
git clone <this repo> && cd lumen
./scripts/bundle.sh          # produces build/Lumen.app with libmpv bundled inside
open build/Lumen.app
```

The app is ad-hoc signed. On first launch, right-click it and choose Open. macOS asks again for access to folders such as Downloads after each rebuild; signing with your own developer certificate stops that.

Run `build/Lumen.app/Contents/MacOS/Lumen --mute movie.mkv` to open a file from the command line, silently.

## TMDB key

Posters and details need a free TMDB API key: create an account at themoviedb.org, open Settings → API, then paste the key into Lumen → Settings (⌘,). Your key stays on your Mac. Without a key the player and library still work, with generated placeholder posters.

This product uses the TMDB API but is not endorsed or certified by TMDB.

## Development

```sh
swift build
swift test      # filename parser, library and progress tests
```

## License

GPL-3.0-or-later. Lumen bundles libmpv and FFmpeg builds that are GPL-licensed.
