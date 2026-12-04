# Kinora plugins

A Kinora plugin is an [mpv script](https://mpv.io/manual/stable/#lua-scripting), written in Lua or JavaScript. Scripts can add key bindings, items in the player's right-click menu, notices, options in Settings, change player settings, react to events and more.

## Install

The easiest way: **Settings → Plugins → Plugin Store**. Choose **Install**; when a newer version is out the button says **Update**. Every download is checked against the checksum in the store's catalogue and is not installed if it does not match.

To install a plugin from elsewhere, open **Settings → Plugins** and choose **Install File…** (a `.lua`, `.js` or `.zip` file) or **Install Folder…** (a folder with `main.lua` or `main.js`). New plugins start right away. Turning one off, or replacing one that is running, takes effect after a restart.

You can also copy plugins into the Plugins folder yourself (**Open Plugins Folder**, then **Rescan**). On a Mac it is `~/Library/Application Support/Kinora/desktop/Plugins`.

Plugins run with full access to the player and your user account, so only install ones you trust.

## Official plugins

In [`plugins/`](../plugins). Install a folder with **Install Folder…**, or zip it.

| Plugin | Keys | What it does |
| --- | --- | --- |
| `sleep-timer` | Z | Pauses after 15, 30, 45, 60 or 90 minutes (an option), or at the end of the video. Press again for the next choice. |
| `auto-crop` | C | Cuts off black bars; press again to undo. |
| `skip-black` | K | While on, black stretches (2 s or more, an option) play at 8× (an option) with the sound off. |
| `bookmarks` | B, J, Shift+J | Adds or removes a bookmark, jumps to the next or previous one. Saved per file. |

Each also has items under **Plugins** in the player's right-click menu. Auto-crop and Skip black switch hardware decoding to its copy mode while they look at frames.

## Publish to the store

The store's catalogue is `index.json` in the [`plugins` release](https://github.com/shahriyardx/kinora/releases/tag/plugins). [`.github/workflows/plugins.yml`](../.github/workflows/plugins.yml) rebuilds it with [`plugins/build-store.py`](../plugins/build-store.py) whenever `plugins/` changes on `main`.

- **Official plugins:** a folder in `plugins/` with `main.lua` (or `main.js`) and a `plugin.json` with title, version, author and description. Each change needs a higher `version`: the build stops otherwise.
- **Community plugins:** host a `.zip` of your plugin (for example as a GitHub release asset) and open a pull request adding it to [`plugins/community.json`](../plugins/community.json):

  ```json
  { "name": "my-plugin", "title": "My Plugin", "version": "1.0.0", "author": "You",
    "description": "What it does, in a sentence or two.", "homepage": "https://github.com/you/my-plugin",
    "url": "https://github.com/you/my-plugin/releases/download/v1.0.0/my-plugin-1.0.0.zip",
    "sha256": "<sha256 of the zip: shasum -a 256 my-plugin-1.0.0.zip>" }
  ```

  `name` must be the folder name inside the zip. Use a new zip URL for each version; the build checks that the zip matches `sha256`. A maintainer reads the code before merging.

## Write one

[`plugins/llms.txt`](../plugins/llms.txt) is the full reference: folder layout, `plugin.json` (title, author, version, description, options), the `kinora-toast` and `kinora-menu` messages, keys, and limits. It is written so you can also hand it to an AI assistant that writes the plugin for you.

The smallest plugin, one file:

```lua
-- hello.lua: press "h" to show the current position
mp.add_key_binding("h", "hello", function()
    local pos = mp.get_property_number("time-pos", 0)
    mp.commandv("script-message", "kinora-toast", string.format("You are %d seconds in", pos))
end)
```

A copy is in [`examples/plugins/hello.lua`](../examples/plugins/hello.lua).
