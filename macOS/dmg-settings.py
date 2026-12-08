# Layout of the installer window, read by dmgbuild (https://github.com/dmgbuild/dmgbuild),
# which writes the Finder settings (.DS_Store) without driving Finder. package.sh passes
# the paths with -D app=... -D background=... -D icon=...
# The icon centers must match the arrow drawn by MakeBackground.mm.
import os.path

app = defines["app"]
app_name = os.path.basename(app)

format = "UDZO"
filesystem = "HFS+"
size = None

files = [app]
symlinks = {"Applications": "/Applications"}
hide_extensions = [app_name]

icon = defines["icon"]
background = defines["background"]

show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
sidebar_width = 0

# the picture is 600x422, taller than its content, so the bottom may hide under the title
# bar on macOS versions that count it in the window bounds
window_rect = ((200, 160), (600, 422))
default_view = "icon-view"
include_icon_view_settings = True
arrange_by = None
grid_offset = (0, 0)
grid_spacing = 100
label_pos = "bottom"
text_size = 13
icon_size = 112
icon_locations = {
    app_name: (150, 200),
    "Applications": (450, 200),
}
