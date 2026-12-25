#!/bin/bash
# Build LandOfBooks and put it into /Applications, in place of an earlier copy.
#   script/install.sh            build and install
#   script/install.sh FOLDER     install into another folder, to try it out
# The library, the places in books and the access to files are kept: they live in the
# app's container, which this script never touches.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
id=local.landofbooks.reader
name=LandOfBooks.app
folder="${1:-/Applications}"
built="$root/build/macos/Build/Products/Release/$name"
app="$folder/$name"
new="$folder/.$name.new"
old="$folder/.$name.old"

stop() { echo "$1" >&2; exit 1; }
id_of() { /usr/bin/plutil -extract CFBundleIdentifier raw "$1/Contents/Info.plist" 2>/dev/null || true; }
# Only a real folder with this app's identifier may be replaced or removed.
is_ours() { [ -d "$1" ] && [ ! -L "$1" ] && [ "$(id_of "$1")" = "$id" ]; }
exists() { [ -e "$1" ] || [ -L "$1" ]; }

[ -d "$folder" ] || stop "$folder is not a folder."
[ -w "$folder" ] || stop "$folder cannot be written to. An administrator account is needed."
for path in "$app" "$new" "$old"; do
  if exists "$path" && ! is_ours "$path"; then
    stop "$path is something else, not LandOfBooks. Nothing was changed."
  fi
done
# The last run was interrupted between its two steps.
if exists "$old" && ! exists "$app"; then mv "$old" "$app"; fi

# Xcode does not always sign the bundle again after a partial build, so it starts from
# nothing. A copy that runs from the build folder must not lose its files.
if /usr/bin/pgrep -f "$built/Contents/MacOS/" >/dev/null; then
  stop "LandOfBooks is running from the build folder. Quit it and try again. Nothing was changed."
fi
if exists "$built"; then rm -rf "${built:?}"; fi

echo "Building…"
. "$root/env.sh"
(cd "$root" && flutter build macos --release)
is_ours "$built" || stop "The build made no app. Nothing was changed."
/usr/bin/codesign --verify --deep --strict "$built" || stop "The signature is broken. Nothing was changed."

# Asks every running copy to quit, as Cmd+Q does, and gives it time.
left="$(/usr/bin/osascript -l JavaScript - "$id" <<'JS'
ObjC.import('AppKit')
function run([id]) {
  const all = () => $.NSRunningApplication.runningApplicationsWithBundleIdentifier(id)
  for (let i = 0; i < all().count; i++) all().objectAtIndex(i).terminate
  for (let n = 0; n < 50 && all().count > 0; n++) {
    $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(0.2))
  }
  return all().count
}
JS
)"
[ "$left" = 0 ] || stop "LandOfBooks is still running. Quit it and try again. Nothing was changed."

# The new copy is complete before the old one moves away.
if exists "$new"; then rm -rf "${new:?}"; fi
if exists "$old"; then rm -rf "${old:?}"; fi
/usr/bin/ditto "$built" "$new"
is_ours "$new" || stop "Copying failed. The installed app was not changed."
if exists "$app"; then mv "$app" "$old"; fi
if ! mv "$new" "$app"; then
  if exists "$old"; then mv "$old" "$app"; fi
  stop "Moving failed. The earlier app is back."
fi
if exists "$old"; then rm -rf "${old:?}"; fi

# Books should open in the installed copy, not in the one in the build folder.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
  -u "$built" >/dev/null 2>&1 || true
echo "Installed: $app"
