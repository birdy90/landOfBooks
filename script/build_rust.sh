#!/bin/bash
# Build the Rust core and copy it, with PDFium, into the app's Frameworks folder.
# Runs as an Xcode build phase, before the app is signed.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
. "$root/env.sh"

pdfium="$root/vendor/pdfium/libpdfium.dylib"
# Fetched again unless it is the very library this version of the app is made for.
sum=ac0ad7e1b5719394147d718318a7d0023adb9b316e51dddffb8c77db09f0be2e
echo "$sum  $pdfium" | shasum -a 256 -c - >/dev/null 2>&1 || "$root/script/fetch_pdfium.sh"
echo "$sum  $pdfium" | shasum -a 256 -c -

# Built again when the version in the script that builds it has changed.
libarchive="$root/vendor/libarchive"
version="$(sed -n 's/^version=//p' "$root/script/fetch_libarchive.sh")"
[ -f "$libarchive/libarchive.a" ] && [ "$(cat "$libarchive/VERSION" 2>/dev/null)" = "$version" ] \
  || "$root/script/fetch_libarchive.sh"

# Where cargo is: in .tools/, or wherever it is installed on this Mac.
cargo_bin="$(command -v cargo || echo "$CARGO_HOME/bin/cargo")"
cargo_bin="$(dirname "$cargo_bin")"
[ -x "$cargo_bin/cargo" ] || { echo "error: cargo was not found, see README.md" >&2; exit 1; }

# Xcode puts its bare toolchain first in PATH, and that `cc` finds no system headers.
env -i HOME="$HOME" PATH="$cargo_bin:/usr/bin:/bin:/usr/sbin:/sbin" CARGO_HOME="$CARGO_HOME" RUSTUP_HOME="$RUSTUP_HOME" \
  ${DEVELOPER_DIR:+DEVELOPER_DIR="$DEVELOPER_DIR"} \
  MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-13.0}" \
  RUSTFLAGS="--remap-path-prefix=$root=." CFLAGS="-ffile-prefix-map=$root=." \
  cargo build --release --lib --manifest-path "$root/rust/Cargo.toml" --target-dir "$root/rust/target"

out="${TARGET_BUILD_DIR:?}/${FRAMEWORKS_FOLDER_PATH:?}"
mkdir -p "$out"
for lib in "$root/rust/target/release/liblandofbooks_core.dylib" "$pdfium"; do
  dest="$out/$(basename "$lib")"
  cp -f "$lib" "$dest"
  install_name_tool -id "@rpath/$(basename "$lib")" "$dest" 2>/dev/null
  codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" --timestamp=none "$dest"
done

# The licenses of what the app is made of go with it.
notices="${TARGET_BUILD_DIR:?}/${UNLOCALIZED_RESOURCES_FOLDER_PATH:?}/licenses"
rm -rf "$notices"
mkdir -p "$notices/pdfium"
cp "$root/LICENSE" "$root/THIRD_PARTY_NOTICES.md" "$notices/"
cp "$root/vendor/pdfium/LICENSE" "$root/vendor/pdfium/licenses/"* "$notices/pdfium/"
cp "$libarchive/COPYING" "$notices/libarchive.txt"
PATH="$cargo_bin:$PATH" python3 "$root/script/rust_licenses.py" "$notices/rust-crates.txt"
