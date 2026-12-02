# Kinora plugins

A Kinora plugin is an [mpv script](https://mpv.io/manual/stable/#lua-scripting), written in Lua or JavaScript. Scripts can add key bindings, show on-screen messages, change player settings, react to events and more.

## Install

1. In Kinora, open **Settings → Plugins → Open Plugins Folder**. It is `~/Library/Application Support/Kinora/Plugins`.
2. Put a `.lua` or `.js` file in it, or a folder that contains `main.lua` / `main.js`.
3. Restart Kinora. Turn plugins on or off in **Settings → Plugins** (restart again to apply).

Plugins run with full access to the player and your user account, so only install scripts you trust.

## Write one

```lua
-- hello.lua: press "h" to show the current position
mp.add_key_binding("h", "hello", function()
    local pos = mp.get_property_number("time-pos", 0)
    mp.osd_message(string.format("You are %d seconds in", pos), 3)
end)
```

A copy is in [`examples/plugins/hello.lua`](examples/plugins/hello.lua). See the mpv manual for the full API (`mp.*`, events, properties, commands).

## Notes

- Keys that Kinora already uses (see **Settings → Shortcuts**) go to Kinora first. Other keys are passed to your script.
- Kinora turns off mpv's own on-screen controller, so scripts that draw one will not show.
- Plugins load once at startup.
