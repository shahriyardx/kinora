#pragma once
#include "rust/cxx.h"

// The application object: a QApplication (Qt Widgets) for the tray icon and its menu.
void kinora_create_app(const rust::Vec<rust::String> &args);
int kinora_exec();
// False without a system tray (for example GNOME without an extension).
bool kinora_tray_available();
// Shows the tray icon while sharing is on; `watching` is "<device> is watching <title>" or "".
void kinora_tray_update(bool sharing, rust::Str watching);
// Moves a file or folder to the system Trash (Recycle Bin on Windows); false if it could not.
bool kinora_move_to_trash(rust::Str path);
