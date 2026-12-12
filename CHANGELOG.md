# Changelog

## 0.1.3 - 2026-12-12
- Downloads in the sidebar: every download from another computer with its progress, speed and time left. Pause, resume, retry and cancel there or by right-clicking the title. A download stopped because the other computer turned off continues when it is back
- Delete: right-click a film, series or video (or one episode) and choose Delete… to move its files and their subtitles to the Trash. Only files on this computer
- A downloaded title no longer shows a second card with Download when neither computer found it on TMDB
- Sharing: a computer that restarts shows as on again within a second (it could take up to 25 seconds)
- Downloads show the size, for example "180 MB of 3.0 GB", and the progress on a poster is a thin line
- Settings: every tab tidied: one setting per row with a line between rows, buttons together on the left, a switch for what each watched folder holds, and Clear Watch History asks first
- Home, Movies, Series and Videos say what is missing when empty, also for one device, and keep the device chips so you can switch back. Videos has device chips too
- Sharing: Devices nearby no longer lists this computer
- Styles: Settings → General → Style changes the whole look, not only the colours. Ambient (as before), Cinema (tabs along the top, a big picture, classic titles), Glass (see-through panels over a soft blur), Compact (icon bar, small posters and a list view), Bold (thick outlines, loud colours), Terminal (a green computer screen with tables, keys and ASCII posters), Magazine (serif text like a newspaper), Swiss (black and white, one red accent, big headings) and Catppuccin (soft pastel colours in four flavours). The player keeps its look in every style

## 0.1.2 - 2026-12-12
- Download films and series from another computer: right-click → Download (or Download to…), and watch them when that computer is off. Films go into Videos/Kinora/Movies, series into Videos/Kinora/Series, one folder per film and per season; change the folders in Settings → Library. Series download one episode at a time, and each one plays as soon as it is finished. Subtitles next to the file come along, and a stopped download continues where it stopped
- Sharing: a computer that restarts shows as connected again on both sides within a second; before, both could show each other as off until Settings → Sharing was opened

## 0.1.1 - 2026-12-10
- Mac: clicking Kinora in the Dock opens its window again when it runs in the background (closed with sharing on, or started at login)

## 0.1.0 - 2026-12-10
- Sharing: changes on another computer (new films, posters, names) show within a second, instead of up to 10 seconds
- Sharing: posters added on another computer after you connected now show; before, some never arrived
- Sharing: a computer that closes Kinora shows as off at once

## 0.0.9 - 2026-12-08
- Search clears when you change tabs, and an x button in the search box clears it
- Films, series and the device chip of a computer that is off are hidden until it is on again

## 0.0.8 - 2026-12-05
- LAN sharing: watch the library of another computer on the same home network, without copying files. Turn it on in Settings → Sharing, connect from the other computer and allow it with a 6-digit code
- Titles from other computers join Home, Movies, Series and Videos with the device's name; chips filter by device; watch progress goes back to the computer that has the file
- With sharing on, closing the window keeps Kinora in the system tray; it can also start in the background when you log in
- Settings open from the sidebar on every system
- The update check no longer runs into GitHub's hourly limit, and says so plainly when GitHub refuses

## 0.0.7 - 2026-12-04
- Series pages scroll all the way to the last episode

## 0.0.6 - 2026-12-04
- Plugins: Remove a plugin from Settings → Plugins
- Plugins: an Update button on an installed plugin when the store has a new version
- Plugin Store: install several plugins at once
- Settings → Plugins: tidier Install and Plugins folder buttons

## 0.0.5 - 2026-12-04
- Plugin Store in Settings → Plugins: install and update plugins in one click; every download is checked against the store's checksum
- Install plugins from a .lua or .js file, a folder or a .zip; new plugins start without a restart
- Plugins show their title, author, version and description, and can have options in Settings
- Plugins can add items under Plugins in the player's right-click menu and show notices, and get every key Kinora does not use (also with Ctrl, Alt or Cmd, arrows and F-keys)
- Official plugins: Sleep Timer, Auto-Crop, Skip Black and Bookmarks
- Each file remembers the audio and subtitle track, subtitle and audio delay, and speed you picked
- Night mode in Adjust and Settings → Audio: quieter loud scenes, clearer dialogue
- Previous frame (",", can be changed in Settings → Shortcuts)

## 0.0.4 - 2026-12-03
- Discover: a details page for every film and series: backdrop, runtime or seasons, rating, genres, tagline, director and writers, where to watch, cast and more like this. Also opens from the wishlist
- Discover: play a title's trailer inside Kinora; going back keeps your place and returns to the previous title
- Live TV: a TV guide with categories, numbered channels, quality badges and a panel for the selected channel, plus a Last played button
- Streams: channels you watched recently, playlists with their logos and top categories, and search across all playlists
- Mac: runs on macOS 15 Sequoia or newer (was 26)
- Linux: an ARM64 (aarch64) build for Ubuntu 24.04, Fedora 40 and newer
- A spinner while a file or stream opens, and a clearer message when a stream does not open
- Fix match shows posters, and picking a result no longer also plays the film under the pointer
- Empty Movies and Series pages show how to add them; Refresh Metadata only shows where it applies
- Round window buttons on Windows and Linux

## 0.0.3 - 2026-12-03
- Watched folders: switching a folder back to Auto moves its films and episodes out of Videos again (only plain recordings stay there)

## 0.0.2 - 2026-12-03
- New Videos tab for recordings, downloads and phone clips: frame thumbnails from the video, length and progress, folder filters. Each watched folder can be set to Auto, Movies & series or Videos; "Move to Videos" and "Move to Movies or Series" fix any single title
- Opening a file with Kinora plays it without adding it to the library (use Add, or "Add to Library" in the player menu); only Add and watched folders add
- A sort button on the right of the search row: A–Z, Year, Rating or Recently added (with Hide watched) for Movies and Series; Newest first, Name or Longest for Videos
- Windows and Linux: the window buttons sit on the same row as the back button and the search box
- New logo and app icon
- Mac: a styled install window in the disk image
- Mac: runs on macOS 26 or newer (0.0.1 needed 27.2)

## 0.0.1 - 2026-12-02
- Mac: Kinora is now the same app on Mac, Windows and Linux. Your library, watch progress, wishlist, playlists, plugins and settings are copied over on first launch (needs macOS 27.2 or newer)
- Mac: updates install from inside the app
- Renamed to Kinora. Your library, settings and plugins move over automatically on first launch.
- Playlists downloaded from the web can only list network streams, never files on your Mac
- Subtitle and .torrent downloads no longer crash on a bad link, report server errors, and save under a clean file name; .torrent files over 10 MB are refused
- Series whose TMDB seasons are named differently from your files (for example "Lupin S04" is TMDB's "Part 4") now get their titles and pictures
- Episodes without a TMDB picture get a frame from the video itself, and show "Episode 3" instead of a file name
- Skip Intro, Skip Credits and Next Episode button (also on Return): from chapter names, from an intro you skipped in another episode of the season, and at the end of an episode with no credits chapter
- Discover rows and Streams group chips wrap to the window width instead of scrolling sideways
- Settings: "Check and save" for the TMDB and OpenSubtitles keys tells you whether they work (and how many subtitles you can download a day) instead of saving silently
- Press `?` in the library or the player for an overview of every keyboard shortcut (with your own key bindings) and mouse gesture

## 0.2.0 - 2026-12-01
- Watched folders: new videos in a watched folder are added automatically (FSEvents plus a periodic rescan). Deleted files can be removed from the library; offline folders are never cleaned

## 0.1.0 - 2026-12-01
- Open URL (`⌘U`), YouTube and other sites via yt-dlp, M3U playlists with groups and logos
- Magnet links and .torrent files that play while downloading (bundled Go helper)
- Discover (trending and TMDB search) and a Wishlist
- Up Next queue, previous / next, live stream display
- Plugins (mpv scripts), rebindable keys, picture and sound adjustments
- Timeline preview pictures, mini player, music mode, media keys and Now Playing
- Online subtitle search (OpenSubtitles), update check
- Playback errors now show an alert instead of silently returning to the library

## 0.0.1 - 2026-12-01
First preview release.
- libmpv playback with a Liquid Glass player UI
- TMDB-powered movie and series library that works offline after the first lookup
- Resume and Start Over, Continue Watching, auto-play next episode
- Subtitles, audio tracks, chapters, speed, screenshots, right-click menu
- Settings for playback, video, audio, subtitles, library and advanced mpv options
