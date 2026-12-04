-- Skip black: press "k" (or Plugins → Skip Black in the right-click menu) to turn it on or off.
-- While on, black stretches (gaps between episodes, padding at the end) play fast with the sound
-- off. How long a stretch must be and how fast it plays are plugin options (Settings → Plugins).
-- Looking at each frame needs the decoded frames in memory, so hardware decoding uses its copy
-- mode while this is on (a little more CPU).

local options = { min_seconds = 2, speed = 8 }
require("mp.options").read_options(options, "skip-black")

local LABEL = "kinora-blackframe"

local on = false
local poller = nil
local black_since = nil
local saved = nil -- speed and mute before fast-forwarding
local saved_hwdec = nil

local function say(text)
    mp.commandv("script-message", "kinora-toast", text, "skip-forward")
end

local function show()
    mp.commandv("script-message", "kinora-menu", "skip-black", "Skip Black (K)", on and "yes" or "no")
end

local function slow_down()
    if saved then
        mp.set_property_number("speed", saved.speed)
        mp.set_property_bool("mute", saved.mute)
        saved = nil
    end
end

-- With amount=0 blackframe tags every frame with its share of black pixels. (With a higher amount
-- it tags only black frames, and mpv keeps showing the last tag after the picture comes back.)
local function check()
    local meta = mp.get_property_native("vf-metadata/" .. LABEL) or {}
    local now = mp.get_property_number("time-pos")
    local black = tonumber(meta["lavfi.blackframe.pblack"] or 0) >= 98
    if not black or not now then
        black_since = nil
        slow_down()
        return
    end
    black_since = black_since or now
    if not saved and now - black_since >= options.min_seconds then
        saved = { speed = mp.get_property_number("speed", 1), mute = mp.get_property_bool("mute", false) }
        mp.set_property_bool("mute", true)
        mp.set_property_number("speed", options.speed)
        say("Skipping black…")
    end
end

local function stop()
    if poller then poller:kill(); poller = nil end
    mp.command("no-osd vf remove @" .. LABEL)
    slow_down()
    black_since = nil
    if saved_hwdec then
        mp.set_property("hwdec", saved_hwdec)
        saved_hwdec = nil
    end
end

local function start()
    local hwdec = mp.get_property("hwdec", "no")
    if hwdec ~= "no" and not hwdec:find("copy") then
        saved_hwdec = hwdec
        mp.set_property("hwdec", "auto-copy")
    end
    mp.command("no-osd vf add @" .. LABEL .. ":blackframe=amount=0:threshold=32")
    poller = mp.add_periodic_timer(0.25, check)
end

local function toggle()
    on = not on
    if on then start() else stop() end
    show()
    say("Skip black: " .. (on and "on" or "off"))
end

mp.add_key_binding("k", "skip-black", toggle)
mp.register_script_message("skip-black", toggle)

-- A new video never starts fast-forwarded.
mp.register_event("file-loaded", function()
    black_since = nil
    slow_down()
end)
show()
