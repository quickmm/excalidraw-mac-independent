import os

app = os.path.abspath("build/Excalidraw.app")
files = [app]
symlinks = {"Applications": "/Applications"}
icon = os.path.join(app, "Contents/Resources/Excalidraw.icns")
background = os.path.join(os.environ["DMG_STAGE"], "Setup.png")
icon_locations = {"Excalidraw.app": (167, 195), "Applications": (493, 195)}
window_rect = ((230, 180), (660, 376))
icon_size = 116.0
text_size = 14.0
format = "UDZO"
compression_level = 9
filesystem = "HFS+"
# FinderInfo on the root of the .app makes codesign --strict fail.
hide_extensions = []
show_status_bar = show_tab_view = show_toolbar = show_pathbar = show_sidebar = False
default_view = "icon-view"
