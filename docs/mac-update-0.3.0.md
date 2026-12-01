# Mac app: changes for Kinora 0.3.0

Hand-off for a Claude Code session on a Mac. The Linux/Windows app in `desktop/` got these
fixes and features on 2026-12-01; the Mac app in `Sources/Kinora` still needs them. Each task
names the Mac code to change and the desktop code that already does it (read it for the exact
behaviour, then write the Swift version).

Ground rules:
- Build and test after each task: `swift build` and `swift test`, then run the app (`scripts/bundle.sh`).
- Commit each task on its own, with explicit paths (no `git add -A`).
- Do not push or publish a release; the owner does that.
- Keep the existing style: plain Swift, no new dependencies.

## Required

### 1. Version and changelog
Windows and Linux shipped first, as **v0.0.1** (the old Lumen releases were deleted). Mac users
already run 0.2.0, so the next Mac version must be higher than that (for example 0.3.0) or their
update check will not offer it.
- Build with `KINORA_VERSION=<version>` (`scripts/bundle.sh:26` reads it; also raise its default).
- `CHANGELOG.md`: turn "Unreleased" into `## <version> - <date>` and list what tasks 2–8 changed, in user words.
- Ask the owner how to publish: the Windows/Linux updaters read `releases/latest` too, so a
  Mac-only release becomes "latest" for them as well (they then link to the release page).
  Best is one release with all files, built together.

### 2. Security: web playlists may only point at web streams
`Sources/Kinora/Streams.swift:32` (`M3U.parse`) accepts any line as a channel URL. A playlist
downloaded from the web can therefore list `file:///…`, `/Users/…` or other local paths and
mpv protocols, and Kinora plays them when clicked.
- Rule (desktop: `desktop/core/src/m3u.rs`, `allowed_channel(url, remote_playlist)`): when the
  playlist itself came from `http(s)://`, keep only channels whose URL scheme is a network scheme
  (`http`, `https`, `rtmp`, `rtmps`, `rtsp`, `rtsps`, `rtp`, `udp`, `mms`, `mmsh`, `srt`). A playlist opened from a
  local file may keep local entries.
- Apply it both when a playlist is added/refreshed (`Streams.swift:113` `add(source:name:)`) and when
  saved playlists load from disk (older saves may already hold such entries).
- Add a unit test with a remote playlist that mixes an `https://` channel, a `file://` one and a
  bare `/path`: only the first survives.

### 3. Subtitle download: no crash, check server errors
`Sources/Kinora/SubtitleSearch.swift:65` (`download(fileID:name:user:password:)`):
- Line 70 force-unwraps `URL(string: link)!`. A bad `link` from the server crashes the app. Use
  `guard let url = URL(string: link), url.scheme == "https"` and throw a readable error.
- `request(_:)` (line 41) and the final download do not check the HTTP status. Throw on non-2xx and
  show the server's message where there is one (desktop: `desktop/core/src/opensubs.rs`).
- File name (line 73): only `/` is replaced. Also replace `\ : ? * " < > |` and control characters,
  strip leading dots, and fall back to `subtitle` when empty (desktop: `safe_file_name` in
  `desktop/core/src/util.rs`).

### 4. `.torrent` links: size cap and safe file name
`Sources/Kinora/AppModel.swift:144-147` downloads a `.torrent` URL with no size limit and saves it
under `u.lastPathComponent` (decoded from the URL, so it can contain odd characters).
- Refuse responses larger than 10 MB (check `expectedContentLength` and the received size).
- Save into Kinora's own cache folder (`Caches/Kinora/downloads`), with the name cleaned as in task 3.
- Desktop reference: `download_torrent_file` in `desktop/core/src/torrent.rs` (`MAX` = 10 MB).

### 5. Season matching by name ("Part 4")
`Sources/Kinora/Library.swift:222` asks TMDB for the season with the files' number. Release names
follow the streaming service, TMDB sometimes does not: "Lupin S04" files are TMDB's season 3,
named "Part 4". Today those episodes get no titles or pictures.
- Decode `seasons: [{season_number, name}]` in `TMDBDetail` (`Sources/Kinora/TMDB.swift:17`; the
  detail call already returns it).
- Pick TMDB's season like `season_for` in `desktop/core/src/tmdb.rs`: a season whose name is
  exactly "<word> <n>" with word in part / volume / vol. / season / book / chapter (any case) and
  n = the files' season wins; otherwise the same number if TMDB has it; otherwise skip.
- Match episodes by `episode_number` within that TMDB season, but write them to the items with
  the files' season number.
- Port the unit test `parts_map_by_name` from `tmdb.rs` (Lupin: seasons [1 "Season 1", 2 "Part 3",
  3 "Part 4"] → files' 1→1, 3→2, 4→3, 5→none).

## Wanted (same behaviour as desktop)

### 6. Episode pictures from the video itself
When TMDB has no still for an episode (or the series has no match), take one frame from the file.
- Desktop: `grab_frame` in `desktop/src/bridge/thumbs.rs` and `grab_frames` / `frame_name` in
  `desktop/src/bridge/library.rs`.
- Use a headless mpv like `Sources/Kinora/Thumbnailer.swift:40` (`setup`), not AVFoundation (it
  cannot open MKV). Options: `vo=null ao=null aid=no sid=no pause=yes hwdec=no load-scripts=no
  ytdl=no hr-seek=no vf=scale=480:-2 start=20% screenshot-jpeg-quality=85`; `loadfile`, wait for
  `MPV_EVENT_PLAYBACK_RESTART` (20 s timeout), then `screenshot-to-file <tmp>.jpg video` and rename.
- Save as `frame_<16 hex FNV-1a of the file path>.jpg` in the images folder, set it as the item's
  `stillFile`, save the library. Reuse an existing file instead of grabbing again.
- Run after each metadata pass, one file at a time, off the main thread; remember files that failed
  this session and skip them. Series only (movies have posters).
- A later TMDB still replaces the frame (the normal enrich path already overwrites `stillFile`).

### 7. Episode names without TMDB data
`Sources/Kinora/TitleDetail.swift:82` shows the raw file name when an episode has no name.
Show "3. Title" with a TMDB name, "Episode 3" without one, and the file name only when the
episode number is unknown too.

### 8. No sideways scrolling rows
The desktop app shows every poster row as a grid that wraps to the width.
- `Sources/Kinora/DiscoverView.swift:60` (`row(_:_:)`): replace the horizontal `ScrollView` +
  `LazyHStack` with a `LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 200), spacing: 18)])`
  like the one at line 192. Card width follows the column; poster stays 2:3.
- `Sources/Kinora/StreamsView.swift:84`: the group chips wrap onto more lines instead of scrolling
  sideways (a simple flow `Layout`); past three lines, make that area scroll vertically.
- Home (`LibraryView.swift:97`) already uses a grid; no change.

## Check before handing back
- `swift build` and `swift test` pass.
- A web M3U with a `file://` entry shows only its network channels.
- A series folder named like `Lupin.S04…` gets TMDB's "Part 4" titles after Refresh All Metadata.
- A series with no TMDB match shows a frame per episode and "Episode N" names.
- Discover rows and Streams chips wrap; nothing scrolls sideways.
