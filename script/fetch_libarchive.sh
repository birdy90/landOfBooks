#!/bin/bash
# Download the pinned libarchive sources and build a static library in vendor/libarchive.
# The one that comes with macOS has no public headers, so the App Store may not accept an
# app that uses it. libarchive reads files from strangers, so move to a newer release now
# and then: change the version and the checksum.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
version=3.8.12
sum=6f7a14d9988277aa115ef9b6c83a4aaae8e0ff0aa5861ed1e743dbd81f4d7454
url=https://github.com/libarchive/libarchive/releases/download/v$version/libarchive-$version.tar.gz
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
curl -fsSL -o "$tmp/libarchive.tar.gz" "$url"
echo "$sum  $tmp/libarchive.tar.gz" | shasum -a 256 -c -
tar xzf "$tmp/libarchive.tar.gz" -C "$tmp"

# A clean environment, so that nothing installed on this Mac gets into the library.
# Only zlib and bzip2 of macOS are used, both of them public.
run() {
  env -i HOME="$HOME" PATH=/usr/bin:/bin:/usr/sbin:/sbin ${DEVELOPER_DIR:+DEVELOPER_DIR="$DEVELOPER_DIR"} "$@"
}
cd "$tmp/libarchive-$version"
run ./configure --quiet --enable-static --disable-shared \
  --disable-bsdtar --disable-bsdcat --disable-bsdcpio --disable-bsdunzip \
  --disable-acl --disable-xattr \
  --without-lzma --without-zstd --without-lz4 --without-libb2 \
  --without-openssl --without-nettle --without-mbedtls --without-xml2 --without-expat \
  CC=/usr/bin/cc CFLAGS="-O2 -arch arm64 -mmacosx-version-min=13.0 -ffile-prefix-map=$tmp=." \
  >"$tmp/configure.log" 2>&1 || { tail -30 "$tmp/configure.log" >&2; exit 1; }
run make -j8 libarchive.la >"$tmp/make.log" 2>&1 || { tail -30 "$tmp/make.log" >&2; exit 1; }

mkdir -p "$root/vendor/libarchive"
cp .libs/libarchive.a COPYING "$root/vendor/libarchive/"
echo "$version" >"$root/vendor/libarchive/VERSION"
