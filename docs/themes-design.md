# Themes: design

Status: design approved in conversation on 2026-12-12; this document is the reference for the implementation plan.

## Goal

The desktop app (Linux and Windows) ships 10 colour themes, 7 dark and 3 light, and a "Follow system" choice. The
user picks one in Settings. The whole app changes at once, without a restart.

Out of scope: themes the user makes or loads from a file, the Mac app (a separate Swift app), fonts and sizes
(every theme uses Bricolage Grotesque + Inter at today's sizes), and colours taken from posters (the hero banner
and title page keep their poster-tinted look in every theme).

## The themes

`ambient` is today's look and the default. Every colour below passes these contrast checks on both `bg` and
`side` (WCAG ratio): `text` ≥ 7, `soft` and `muted` ≥ 4.5, `dim` and `accent` ≥ 3, `onAccent` on `accent` ≥ 4.5.

| id | Name | Kind | bg | side | panel | text | soft | muted | dim | accent | onAccent |
|----|------|------|----|------|-------|------|------|-------|-----|--------|----------|
| ambient | Ambient | dark | #0b141b | #0f1a22 | #0f1a21 | #f2f5f7 | #c9d3d9 | #97a6b0 | #6f8290 | #7fd3ea | #0b141b |
| midnight | Midnight | dark | #000000 | #0a0a0b | #111113 | #f5f5f5 | #d0d0d0 | #9a9a9a | #6e6e6e | #8ab4ff | #000000 |
| ember | Ember | dark | #15100d | #1b1410 | #1e1612 | #f7f1ec | #dacfc6 | #a8998c | #7d6e62 | #ff9a5c | #15100d |
| forest | Forest | dark | #0c1510 | #101b15 | #122019 | #eef5f0 | #c8d8cd | #93a99a | #6a8172 | #6fdc9a | #0c1510 |
| plum | Plum | dark | #130f1a | #181320 | #1c1626 | #f4f1f8 | #d4cce0 | #a497b5 | #786b8a | #c49bff | #130f1a |
| rose | Rose | dark | #170e12 | #1d1217 | #22151b | #f8f0f3 | #e0ccd4 | #b095a1 | #846a76 | #ff8fb3 | #170e12 |
| slate | Slate | dark | #141516 | #1a1b1d | #1f2022 | #f1f2f3 | #cfd1d4 | #9b9fa4 | #71757b | #b4c3d4 | #141516 |
| daylight | Daylight | light | #f6f8fa | #eceff3 | #ffffff | #14202a | #33424e | #56636e | #6f7c87 | #0a76b3 | #ffffff |
| paper | Paper | light | #f7f2e9 | #efe8db | #fffaf2 | #2a2119 | #4a3f34 | #665a4d | #807360 | #a54d24 | #ffffff |
| mint | Mint | light | #f1f7f3 | #e5f0e9 | #fbfffc | #13241b | #2f4639 | #4f6858 | #688071 | #0f7a4f | #ffffff |

`panel` (menus, sheets, dialogs) is drawn at 97 % opacity, as today.

Colours that are the same for every theme of one kind:

| Token | Dark themes | Light themes | Use |
|-------|-------------|--------------|-----|
| ink | #ffffff | #000000 | base of the see-through tints below |
| card | ink at 4.5 % | ink at 4 % | card and field backgrounds |
| line | ink at 12 % | ink at 14 % | borders and dividers |
| hover | ink at 14 % | ink at 8 % | hovered rows and buttons |
| danger | #ff6b6b | #c93434 | errors, remove buttons |
| good | #5bd49a | #1a8f57 | "connected", "installed" and other OK states |

"Follow system" (`system`) uses Ambient when the OS is in dark mode and Daylight when it is in light mode
(`Qt.styleHints.colorScheme`). It follows a change of the OS setting while Kinora runs.

## The setting

New key `theme` in `Settings` (`crates/kinora-core/src/prefs.rs`): a string, default `"ambient"`. Values: `system`
or one of the 10 ids. An unknown value (a typo in the file, a theme removed in a later version) shows Ambient; the
file is not rewritten.

The existing `appearance` key stays as it is. It belongs to the Mac app's settings format and the desktop app does
not read it. A new key keeps today's users on Ambient: `appearance` defaults to `system`, which would switch some
of them to Daylight without asking.

## Theme.qml

`crates/kinora/qml/Theme.qml` stays the single place for colours, and every existing token keeps its name, so the
about 370 places that read `Theme.<token>` do not change.

- A table `themes` holds the 10 colour sets and their names (for Settings).
- `chosen` reads `Config.s.theme`; `current` is the id in use after resolving `system` and unknown values.
- Each colour token becomes a binding to the current set, so a change of the setting repaints the app at once.
- New tokens: `light` (bool), `ink`, `onAccent`, `good`, and `video` (see below).
- `themes` and `current` are also what Settings uses to draw the swatches.

## Colours outside Theme.qml

About 75 places set their own colour. Each one moves to a token:

- `Qt.rgba(1, 1, 1, a)` on app surfaces becomes `Theme.alpha(Theme.ink, a)`. Where the value matches `card`,
  `line` or `hover`, it uses that token instead.
- Text and icons on an accent fill use `Theme.onAccent` (today `Theme.bg`, for example in `KButton`).
- `#5bd49a` becomes `Theme.good`; reds become `Theme.danger`.
- Colours copied from a token (for example `Qt.rgba(0.5, 0.83, 0.92, a)`, the Ambient accent) become
  `Theme.alpha(Theme.accent, a)`.
- Fixed colours with their own meaning stay: the purple-to-orange picture behind the subtitle preview (Settings →
  Subtitles; it stands in for a video frame), and the dark badges drawn on top of poster images.

SVG icons are drawn through `components/Icon.qml`, which tints them. Any icon drawn without a tint on an app
surface gets `tint: Theme.text` (or the colour of the text beside it), so white icons do not vanish on light
themes.

## Parts that stay dark

Everything drawn on top of video is dark in every theme, because video is mostly dark and light controls over it
would flash. This is the player (`PlayerView.qml`), its panels and menus (`AdjustPanel.qml`, `UpNext.qml`, track
and speed menus), the scrub bar, and anything else opened over the playing video.

The player and the app's pages are never on screen together (Settings opened from the player hides the player).
So while the player is shown, `Theme` itself serves the Ambient set with the current theme's `accent`
(`Theme.inPlayer`, set by `Main.qml`), and the player files need no change. The player still shows the chosen
accent colour; the contrast test checks each accent on Ambient's background too.

## Hero banner and title page

The poster-tinted banner on Home and the backdrop on title pages fade into `Theme.bg`, as today. On a light theme
the poster's dark tint is turned pale and its bright accent dark (`Theme.posterTint`, `Theme.posterAccent`), the
banner fades into the light background, and the title and buttons on it use `Theme.text`. Text and icons drawn
on poster images and the dark badges over them use `Theme.onImage` (light in every theme). The fade must be strong
enough that this text is readable on any poster; the screenshot check below covers it, with posters that are
light and dark.

## Settings

A new "Appearance" section at the top of Settings → General replaces the comment in `SettingsPage.qml` that says
Appearance is left out.

- One grid of 11 swatches: "Follow system" first, then the 10 themes in the order of the table above.
- Each swatch is a small card painted in that theme: its `bg`, a `side` strip, a line of `text` and an `accent`
  dot, with the theme's name under it. "Follow system" shows Ambient and Daylight split down the middle.
- The chosen swatch has an accent ring. Click, or Tab to it and press Space/Return, to choose.
- Choosing saves `theme` and the app changes at once.

## Checks

- A small test, run with `cargo test`, reads the 10 colour sets and fails if any pair breaks the contrast rules in
  "The themes".
- Screenshots: each main page (Home, a title page, Movies grid, Settings, Downloads, Streams) and the player in
  each of the 10 themes, taken on a hidden virtual screen (Xvfb; nothing opens on the user's desktop) with
  temporary folders and a copy of the library. They are collected into one local HTML page for the owner to look
  through. "Follow system" is checked by the owner by hand, by switching the OS between dark and light.
- Search check: no `Qt.rgba(1, 1, 1` and no `"#` colour is left in the `.qml` files outside `Theme.qml`, except
  the fixed colours listed above. The SVG files in `qml/icons/` are not counted: `Icon.qml` tints them.
