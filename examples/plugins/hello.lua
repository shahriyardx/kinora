-- Example Kinora plugin. Install it with Settings → Plugins → Install File…
-- Press "h" while a video plays to show a notice with the current position.
mp.add_key_binding("h", "kinora-hello", function()
    local pos = mp.get_property_number("time-pos", 0)
    mp.commandv("script-message", "kinora-toast", string.format("Hello from a plugin! You are %d seconds in.", pos))
end)
