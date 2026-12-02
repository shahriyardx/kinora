# dmgbuild settings for the Kinora disk image (run by build.sh:
# dmgbuild -s settings.py -D app=<Kinora.app> -D dir=<this folder> -D icon=<AppIcon.icns> Kinora <out.dmg>).
import os

app = defines["app"]

files = [app]
symlinks = {"Applications": "/Applications"}
icon = defines["icon"]
background = os.path.join(defines["dir"], "background.tiff")
format = "UDZO"

default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
# 400 points of picture plus the 32-point title bar.
window_rect = ((200, 120), (660, 432))
icon_size = 128
text_size = 13
arrange_by = None
icon_locations = {"Kinora.app": (170, 210), "Applications": (490, 210)}
