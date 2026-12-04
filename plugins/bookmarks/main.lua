-- Bookmarks: "b" adds a bookmark at the current position (or removes one within 3 seconds of it),
-- "j" jumps to the next bookmark and "J" (Shift+J) to the previous one; the same are under Plugins in
-- the right-click menu. Saved per file in bookmarks.json next to this script, so they survive restarts.

local utils = require "mp.utils"

local FILE = utils.join_path(mp.get_script_directory(), "bookmarks.json")
local NEAR = 3

local function say(text)
    mp.commandv("script-message", "kinora-toast", text, "bookmark")
end

local function load()
    local f = io.open(FILE, "r")
    if not f then return {} end
    local data = utils.parse_json(f:read("*a"))
    f:close()
    return type(data) == "table" and data or {}
end

local all = load()

local function save()
    local f = io.open(FILE, "w")
    if not f then
        mp.msg.error("cannot write " .. FILE)
        return
    end
    f:write(utils.format_json(all))
    f:close()
end

local function fmt(t)
    return string.format("%d:%02d:%02d", math.floor(t / 3600), math.floor(t % 3600 / 60), math.floor(t % 60))
end

local function marks()
    local path = mp.get_property("path")
    if not path then return nil end
    all[path] = all[path] or {}
    return all[path], path
end

local function toggle()
    local list, path = marks()
    local now = mp.get_property_number("time-pos")
    if not list or not now then return end
    for i, t in ipairs(list) do
        if math.abs(t - now) <= NEAR then
            table.remove(list, i)
            if #list == 0 then all[path] = nil end
            save()
            say("Bookmark removed: " .. fmt(t))
            return
        end
    end
    table.insert(list, now)
    table.sort(list)
    save()
    say(string.format("Bookmark %d of %d: %s", #list, #list, fmt(now)))
end

local function jump(dir)
    local list = marks()
    local now = mp.get_property_number("time-pos")
    if not list or not now then return end
    if #list == 0 then
        say("No bookmarks yet: press B to add one")
        return
    end
    -- Wraps around; a little slack so a repeated press does not land on the bookmark just reached.
    local target, n = nil, nil
    if dir > 0 then
        for i, t in ipairs(list) do
            if t > now + 1 then target, n = t, i break end
        end
        target, n = target or list[1], n or 1
    else
        for i = #list, 1, -1 do
            if list[i] < now - 1 then target, n = list[i], i break end
        end
        target, n = target or list[#list], n or #list
    end
    mp.commandv("seek", target, "absolute", "exact")
    say(string.format("Bookmark %d of %d: %s", n, #list, fmt(target)))
end

local function next_mark() jump(1) end
local function previous_mark() jump(-1) end

for _, b in ipairs({
    { "b", "bookmark-toggle", toggle, "Add or Remove Bookmark (B)" },
    { "j", "bookmark-next", next_mark, "Next Bookmark (J)" },
    { "J", "bookmark-previous", previous_mark, "Previous Bookmark (Shift+J)" },
}) do
    mp.add_key_binding(b[1], b[2], b[3])
    mp.register_script_message(b[2], b[3])
    mp.commandv("script-message", "kinora-menu", b[2], b[4])
end
