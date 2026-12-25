#!/bin/bash
# Make the Linux packages from a built bundle: tar.gz, deb, rpm and AppImage.
#
# Usage: package_linux.sh BUNDLE_FOLDER VERSION OUTPUT_FOLDER
#
# Runs on Ubuntu 22.04 with `patchelf` and `rpm` installed. The bundle must be built on
# the oldest system the packages are for.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
bundle="$(cd "$1" && pwd)"
version="$2"
mkdir -p "$3"
out="$(cd "$3" && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

app="$tmp/LandOfBooks"
cp -R "$bundle" "$app"
cp "$root"/linux/packaging/* "$app/"
chmod +x "$app/landofbooks" "$app/install.sh"

# Fedora and openSUSE have no `libbz2.so.1.0`, the name Debian gives it, so it goes along.
cp -L /usr/lib/x86_64-linux-gnu/libbz2.so.1.0 "$app/lib/"
cp /usr/share/doc/libbz2-1.0/copyright "$app/licenses/bzip2.txt"
patchelf --set-rpath '$ORIGIN' "$app/lib/liblandofbooks_core.so"

tar czf "$out/LandOfBooks-linux-x64.tar.gz" -C "$tmp" LandOfBooks

# What the deb and the rpm install: the app in /opt, a command, a menu entry and an icon.
tree="$tmp/tree"
mkdir -p "$tree/opt" "$tree/usr/bin" "$tree/usr/share/applications" \
  "$tree/usr/share/icons/hicolor/256x256/apps"
cp -R "$app" "$tree/opt/landofbooks"
rm "$tree/opt/landofbooks/install.sh" "$tree/opt/landofbooks/landofbooks.desktop" \
  "$tree/opt/landofbooks/landofbooks.png"
ln -s /opt/landofbooks/landofbooks "$tree/usr/bin/landofbooks"
cp "$root/linux/packaging/landofbooks.desktop" "$tree/usr/share/applications/"
cp "$root/linux/packaging/landofbooks.png" "$tree/usr/share/icons/hicolor/256x256/apps/"
chmod -R u+w,go-w,a+rX "$tree"

# deb: Debian, Ubuntu, Mint and others made from them.
deb="$tmp/deb"
cp -a "$tree" "$deb"
mkdir "$deb/DEBIAN"
cat >"$deb/DEBIAN/control" <<CONTROL
Package: landofbooks
Version: $version
Architecture: amd64
Maintainer: Grigorii Bederdinov <bederdinov.go@gmail.com>
Installed-Size: $(du -sk "$tree" | cut -f1)
Depends: libc6 (>= 2.35), libstdc++6, libgtk-3-0t64 | libgtk-3-0, libegl1, libgles2, zlib1g, libglib2.0-bin, xdg-utils, fontconfig
Section: text
Priority: optional
Homepage: https://github.com/birdy90/landOfBooks
Description: Quiet, offline book reader
 Reads PDF, DjVu, EPUB, FB2, MOBI, AZW3, comics (CBZ, CBR), TXT, RTF and DOC.
CONTROL
dpkg-deb --root-owner-group --build "$deb" "$out/landofbooks_${version}_amd64.deb"

# rpm: Fedora and openSUSE. The libraries it needs are found by their file names, which
# are the same on both; the ones it brings along are neither required nor offered.
cat >"$tmp/landofbooks.spec" <<SPEC
%global debug_package %{nil}
%global __strip /bin/true
%global _build_id_links none
%global __provides_exclude_from ^/opt/.*$
%global __requires_exclude ^(libflutter_linux_gtk|libfile_selector_linux_plugin|liblandofbooks_core|libpdfium|libapp|libbz2)\\\\.so.*$

Name: landofbooks
Version: $version
Release: 1
Summary: Quiet, offline book reader
License: PolyForm-Strict-1.0.0
URL: https://github.com/birdy90/landOfBooks
Requires: /usr/bin/gio
Requires: /usr/bin/xdg-open
Requires: /usr/bin/fc-list
# Flutter loads these while it runs, so they are not found by themselves.
Requires: libEGL.so.1()(64bit)
Requires: libGLESv2.so.2()(64bit)

%description
Reads PDF, DjVu, EPUB, FB2, MOBI, AZW3, comics (CBZ, CBR), TXT, RTF and DOC.

%install
mkdir -p %{buildroot}
cp -a $tree/. %{buildroot}/

%files
/opt/landofbooks
/usr/bin/landofbooks
/usr/share/applications/landofbooks.desktop
/usr/share/icons/hicolor/256x256/apps/landofbooks.png
SPEC
rpmbuild -bb --define "_topdir $tmp/rpm" "$tmp/landofbooks.spec"
cp "$tmp"/rpm/RPMS/x86_64/*.rpm "$out/landofbooks-$version-1.x86_64.rpm"

# AppImage: one file that runs without being installed. GTK 3 is the system's.
tool() {
  curl -fsSL -o "$tmp/$1" "$2"
  echo "$3  $tmp/$1" | sha256sum -c -
}
tool appimagetool https://github.com/AppImage/appimagetool/releases/download/1.9.1/appimagetool-x86_64.AppImage \
  ed4ce84f0d9caff66f50bcca6ff6f35aae54ce8135408b3fa33abfc3cb384eb0
tool runtime https://github.com/AppImage/type2-runtime/releases/download/20251108/runtime-x86_64 \
  2fca8b443c92510f1483a883f60061ad09b46b978b2631c807cd873a47ec260d
chmod +x "$tmp/appimagetool"
dir="$tmp/AppDir"
cp -R "$app" "$dir"
rm "$dir/install.sh"
ln -s landofbooks "$dir/AppRun"
cp "$dir/landofbooks.png" "$dir/.DirIcon"
ARCH=x86_64 "$tmp/appimagetool" --appimage-extract-and-run --no-appstream \
  --runtime-file "$tmp/runtime" "$dir" "$out/LandOfBooks-$version-x86_64.AppImage"
