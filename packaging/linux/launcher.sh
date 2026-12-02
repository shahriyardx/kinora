#!/bin/sh
# Starts the bundled Kinora. Libraries are found through RUNPATH and Qt paths
# through bin/qt.conf, so nothing here leaks into programs Kinora opens
# (browser, file manager, yt-dlp).
here=$(dirname "$(readlink -f "$0")")
# A host Qt's plugins or QML modules would be built for another Qt version.
unset QT_PLUGIN_PATH QML_IMPORT_PATH QML2_IMPORT_PATH
# The only bundled platform theme; gives native (portal) file dialogs.
export QT_QPA_PLATFORMTHEME=xdgdesktopportal
exec "$here/bin/kinora" "$@"
