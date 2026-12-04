-- Sleep timer: press "z" (or Plugins → Sleep Timer in the right-click menu) to pause after a number
-- of minutes, or at the end of this video. Each press moves to the next choice; after the last one
-- the timer is off. The choices are a plugin option (Settings → Plugins).

local options = { minutes = "15,30,45,60,90" }
require("mp.options").read_options(options, "sleep-timer")

local choices = {}
for m in options.minutes:gmatch("%d+") do
    choices[#choices + 1] = tonumber(m)
end
choices[#choices + 1] = "end"

local index = 0
local timer = nil
local cancel

local function say(text)
    mp.commandv("script-message", "kinora-toast", text, "pause")
end

local function show(state)
    mp.commandv("script-message", "kinora-menu", "sleep-timer", "Sleep Timer (Z): " .. state)
end

local function sleep(why)
    mp.set_property_bool("pause", true)
    say("Sleep timer: paused " .. why)
    index = 0
    cancel()
    show("off")
end

-- Pausing just before the end keeps mpv from reaching it, so Kinora does not start the next video.
local function near_end(_, left)
    if left and left > 0 and left <= 1 then
        sleep("at the end of the video")
    end
end

cancel = function()
    if timer then
        timer:kill()
        timer = nil
    end
    mp.unobserve_property(near_end)
end

local function next_choice()
    cancel()
    index = index % (#choices + 1) + 1
    local c = choices[index]
    if c == nil then
        index = 0
        say("Sleep timer: off")
        show("off")
    elseif c == "end" then
        mp.observe_property("time-remaining", "number", near_end)
        say("Sleep timer: at the end of this video")
        show("end of video")
    else
        timer = mp.add_timeout(c * 60, function() sleep("after " .. c .. " minutes") end)
        say("Sleep timer: " .. c .. " minutes")
        show(c .. " min")
    end
end

mp.add_key_binding("z", "sleep-timer", next_choice)
mp.register_script_message("sleep-timer", next_choice)
show("off")
