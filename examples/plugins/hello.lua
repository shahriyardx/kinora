-- Example Lumen plugin. Copy it to ~/Library/Application Support/Lumen/Plugins/ and restart Lumen.
-- Press "h" while a video plays to show a message and the current position.
mp.add_key_binding("h", "lumen-hello", function()
    local pos = mp.get_property_number("time-pos", 0)
    mp.osd_message(string.format("Hello from a plugin! You are %d seconds in.", pos), 3)
end)
