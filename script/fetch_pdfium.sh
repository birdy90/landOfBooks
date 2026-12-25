#!/bin/bash
# Download the pinned PDFium build into vendor/pdfium, with the licenses of what it
# contains. This is the build without V8, so PDF files cannot run JavaScript; do not
# change it for one of the `pdfium-v8` builds. PDFium reads files from strangers, so move
# to a newer release now and then: change the number and both checksums.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
sum=ff40366e606f1e8fc60a1bc263794f386ec6ce0c891f714d87f2e7c38e324110
url=https://github.com/bblanchon/pdfium-binaries/releases/download/chromium/8230/pdfium-mac-arm64.tgz
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
curl -fsSL -o "$tmp/pdfium.tgz" "$url"
echo "$sum  $tmp/pdfium.tgz" | shasum -a 256 -c -
tar xzf "$tmp/pdfium.tgz" -C "$tmp"
mkdir -p "$root/vendor/pdfium"
cp "$tmp/lib/libpdfium.dylib" "$tmp/LICENSE" "$tmp/VERSION" "$root/vendor/pdfium/"
rm -rf "$root/vendor/pdfium/licenses"
cp -R "$tmp/licenses" "$root/vendor/pdfium/"
