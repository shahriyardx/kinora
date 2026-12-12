# Styles

A style is a whole look of the desktop app: corners, fonts, colours, and if it wants, its own
sidebar, poster grid and poster card. The user picks one in Settings → General → Style
(setting `style`, Theme.styleId). Colour themes (Settings → General → Colours) apply only to
styles without their own `palette`. The player always keeps Ambient (Theme.inPlayer).

## Files

- `KStyle.qml`: every value a style can set, with Ambient's defaults and what each one does.
- `Style<Name>.qml`: one per style, setting only what differs. Theme.qml lists them
  (`styleOrder`, `styles`).
- `<id>/`: a style's own parts (QML files). Type names are global to the module, so start each
  with the style's name: `cinema/CinemaNav.qml`, `bold/BoldCard.qml`.
- Fonts: `crates/kinora/fonts/<Font>.ttf` plus its OFL licence text; bundled automatically.
  Load with `FontLoader { source: "../../fonts/<Font>.ttf" }` in the style file.

## What pages read

- `Theme.st.<value>`: the style in use. `Theme.r(n)`: a radius in the style's roundness.
- `Theme.ui`, `Theme.display`, `Theme.mono`: font families. Colours: `Theme.bg`, `Theme.text` …
  (from `palette`, else the colour theme).

## Replaceable parts

All `Component`s in the style file, `null` for Ambient's.

- `nav`: replaces the sidebar. The item gets `property var shell` (the Shell: `section`,
  `settings`, `tab`, `titles`, `videos`, `playlists`, `wishlist`, `downloads`; set
  `shell.section = "movies"`, `shell.detail = ""`, `shell.playlist = ""` to go to a page,
  `shell.tab = "General"` for a settings tab, `shell.settings = false` to leave Settings,
  `shell.openSettings()`). It must have `readonly property string placement: "left"` or
  `"top"`, and size itself: a left nav `height: shell ? shell.height : 0`, a top nav
  `width: shell ? shell.width : 0`. While `shell.settings` is true it must list the settings
  tabs (see Sidebar.qml).
- `library`: replaces the poster grid of Movies, Series and search results. The item gets
  `property var page` (`page.heading`, `page.list` of titles, `page.shell`;
  `page.shell.activate(title)` opens one, `page.shell.titleMenu(title)` its menu) and must have
  `readonly property Flickable scroller` (what scrolls; the top bar frosts when it moves).
- `card`: replaces the inside of a poster card (grids and rows). The item gets `property var card`
  (`card.title`, `card.posterWidth`, `card.hovered`, `card.movie`, `card.resume`,
  `card.subtitle()`); clicks and the right-click menu stay with PosterCard. Card size:
  `posterAspect`, `captionHeight`.
- `backdrop`: drawn behind the whole window.
- `picture`: drawn over every poster and still 100 px or wider (Poster); gets `property var poster`
  (`poster.source`, `poster.name`, `poster.ready`).
- `home`: replaces Home. The item gets `property var shell` and should be a Flickable (what
  scrolls; the top bar frosts when it moves).

## Checks

Build, then take screenshots of every page in the style on a hidden screen:

    cargo build -p kinora --release
    SHOTS_DISPLAY=101 sh crates/kinora/shots.sh target/style-shots <id>

The pictures are `target/style-shots/<id>-<page>.png` (home, movies, series, videos, title,
streams, downloads, settings, player). Ambient must look the same as before.
