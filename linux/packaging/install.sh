#!/bin/sh
# Put LandOfBooks into the application menu of the current user. Keep this folder where it
# is: the menu entry points into it. Run again after moving it.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
data="${XDG_DATA_HOME:-$HOME/.local/share}"
mkdir -p "$data/applications" "$data/icons/hicolor/256x256/apps"
cp "$here/landofbooks.png" "$data/icons/hicolor/256x256/apps/"
# The path is written quoted, as the desktop entry format wants it.
escaped="$(printf '%s' "$here/landofbooks" | sed 's/[\\"`$]/\\\\&/g; s/%/%%/g; s/[&|]/\\&/g')"
sed "s|^Exec=.*|Exec=\"$escaped\" %F|" "$here/landofbooks.desktop" > "$data/applications/landofbooks.desktop"
echo "LandOfBooks is in the application menu."
