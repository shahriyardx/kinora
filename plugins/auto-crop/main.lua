-- Auto-crop: press "c" (or Plugins → Auto-Crop in the right-click menu) while a video plays to cut
-- off black bars; press again to undo.
-- Detection needs the decoded frames in memory, so hardware decoding switches to its copy mode
-- for a moment. mpv 0.37+ crops at display time (`video-crop`); older mpv uses a crop filter,
-- which keeps the copy mode on until the crop is undone.

local DETECT = "kinora-cropdetect"
local CROP = "kinora-crop"
local cropped = false
local busy = false
local saved_hwdec = nil

local function say(text)
    mp.commandv("script-message", "kinora-toast", text, "maximize")
end

local function show()
    mp.commandv("script-message", "kinora-menu", "auto-crop", "Auto-Crop (C)", cropped and "yes" or "no")
end

local function has_video_crop()
    return mp.get_property("video-crop") ~= nil
end

-- Decoding straight to the GPU (not "-copy") hands filters no frames to look at.
local function use_copy_decoding()
    local current = mp.get_property("hwdec-current", "no")
    if current ~= "no" and current ~= "" and not current:find("%-copy$") then
        saved_hwdec = mp.get_property("hwdec")
        mp.set_property("hwdec", "auto-copy")
    end
end

local function restore_decoding()
    if saved_hwdec then
        mp.set_property("hwdec", saved_hwdec)
        saved_hwdec = nil
    end
end

local function undo(quiet)
    if has_video_crop() then
        mp.set_property("video-crop", "")
    else
        mp.command("no-osd vf remove @" .. CROP)
    end
    restore_decoding()
    cropped = false
    show()
    if not quiet then say("Auto-crop: off") end
end

local function detect()
    if not mp.get_property_number("video-params/w") then
        say("Auto-crop: no video")
        return
    end
    if mp.get_property_bool("pause") then
        say("Auto-crop: play the video, then try again")
        return
    end
    busy = true
    use_copy_decoding()
    mp.command("no-osd vf pre @" .. DETECT .. ":cropdetect=limit=0.094:round=2:reset=0")
    say("Auto-crop: looking for black bars…")
    mp.add_timeout(1.5, function()
        local meta = mp.get_property_native("vf-metadata/" .. DETECT) or {}
        mp.command("no-osd vf remove @" .. DETECT)
        busy = false
        local w, h = tonumber(meta["lavfi.cropdetect.w"]), tonumber(meta["lavfi.cropdetect.h"])
        local x, y = tonumber(meta["lavfi.cropdetect.x"]), tonumber(meta["lavfi.cropdetect.y"])
        local vw = mp.get_property_number("video-params/w", 0)
        local vh = mp.get_property_number("video-params/h", 0)
        -- Tiny crops (a dark scene, a few rows of noise) are not worth it.
        if not (w and h and x and y) or w <= 0 or h <= 0 or (vw - w < 8 and vh - h < 8) then
            restore_decoding()
            say("Auto-crop: no black bars found")
            return
        end
        if has_video_crop() then
            mp.set_property("video-crop", string.format("%dx%d+%d+%d", w, h, x, y))
            restore_decoding()
        else
            mp.command(string.format("no-osd vf pre @%s:crop=w=%d:h=%d:x=%d:y=%d", CROP, w, h, x, y))
        end
        cropped = true
        show()
        say(string.format("Auto-crop: %d×%d", w, h))
    end)
end

local function toggle()
    if busy then return end
    if cropped then undo(false) else detect() end
end

mp.add_key_binding("c", "auto-crop", toggle)
mp.register_script_message("auto-crop", toggle)

-- A crop belongs to one video; the next one starts uncropped.
mp.register_event("file-loaded", function()
    if cropped then undo(true) end
end)
show()
