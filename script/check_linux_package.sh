#!/bin/sh
# Install a package on a clean system, then see that every library is found and that the
# app opens a book and stays open. Runs as root in a throwaway container.
#
# Usage: check_linux_package.sh deb|rpm-dnf|rpm-zypper|appimage PACKAGE [SCREENSHOT]
set -eu
kind="$1"
package="$(realpath "$2")"
shot="${3:-}"
root="$(cd "$(dirname "$0")/.." && pwd)"

case "$kind" in
deb)
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq
  apt-get install -y -qq "$package" xvfb xauth imagemagick libgl1-mesa-dri >/dev/null
  ;;
rpm-dnf)
  dnf install -y -q "$package" xorg-x11-server-Xvfb xorg-x11-xauth ImageMagick mesa-dri-drivers >/dev/null
  ;;
rpm-zypper)
  zypper -n -q --no-gpg-checks install "$package" xorg-x11-server-Xvfb xvfb-run xauth ImageMagick Mesa-dri dejavu-fonts >/dev/null
  ;;
appimage)
  pacman -Syu --noconfirm --quiet gtk3 xorg-server-xvfb xorg-xauth imagemagick mesa >/dev/null
  ;;
esac

if [ "$kind" = appimage ]; then
  chmod +x "$package"
  cd /tmp
  "$package" --appimage-extract >/dev/null
  app=/tmp/squashfs-root
  # There is no FUSE in a container.
  export APPIMAGE_EXTRACT_AND_RUN=1
  command="$package"
else
  app=/opt/landofbooks
  command=landofbooks
fi

for file in "$app/landofbooks" "$app"/lib/*.so*; do
  missing="$(LD_LIBRARY_PATH="$app/lib" ldd "$file" | grep 'not found' || true)"
  if [ -n "$missing" ]; then
    echo "$file: $missing"
    exit 1
  fi
done

export XDG_DATA_HOME=/tmp/data
cat >/tmp/try.sh <<END
"$command" "$root/samples/style-check.epub" &
app=\$!
sleep 25
"$command" "$root/samples/locked-check.pdf"
sleep 8
[ -z "$shot" ] || import -window root "$shot"
kill -0 \$app || exit 1
kill \$app
END
timeout 120 xvfb-run -a -s "-screen 0 1100x820x24" sh /tmp/try.sh
if [ -s /tmp/data/landofbooks/panics.log ]; then
  cat /tmp/data/landofbooks/panics.log
  exit 1
fi
echo "$kind: ok"
