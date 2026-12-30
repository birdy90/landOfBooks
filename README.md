# LandOfBooks

A quiet, fully offline book reader for macOS, Linux and Windows: PDF, DjVu, EPUB, FB2 (also zipped), MOBI,
AZW3, comics (CBZ, CBR), and TXT, RTF and Word 97–2004 (DOC) files. It turns pages one by one; continuous scrolling is an option for
each book. Books have search, bookmarks and notes. PDF and DjVu can have their margins cut
off, or their text reflowed to fit the window.

The interface is Flutter (Impeller). Parsing, styles, rendering of PDF and DjVu, covers
and the library are in Rust, connected with flutter_rust_bridge.

Ready builds are on the [releases page](https://github.com/birdy90/landOfBooks/releases):
macOS 13 or later on Apple silicon, Windows x64, and Linux x64 as deb, rpm, AppImage and
tar.gz. They are not signed. The
app is made for the Mac first; the Linux and Windows ones are newer.

A folder can be chosen in the settings: the app watches it while it runs, looks through it again
at launch and each time you come back to the app, and adds new books from it. Books removed from the gallery, and those whose file is gone, are on their own page:
there they can be restored, found again, moved to the Trash or forgotten.

Books can be put into groups, also nested ones, from their menu or by dragging them onto a
group. A group is kept in the library only. A book dragged among the started, unread and
read ones changes its progress with it. With a
books folder, the settings can also move all books into it, keep its subfolders the same as
the groups for the files that are in it, or bring those files back to its top. The wallpaper is one of several drawn patterns or a picture of your own.

## Install on macOS from the sources

    script/install.sh

builds the app and puts it into `/Applications`. It asks a running copy to quit,
replaces only an earlier LandOfBooks, and stops if something else has that name. The
library, the places in books and the access to files stay. `script/install.sh FOLDER`
installs into another folder.

## Build

On a Mac with Apple silicon it needs:

- Xcode
- Flutter 3.50.4 (stable channel, Dart 3.14.4)
- [rustup](https://rustup.rs); it installs the Rust version named in `rust-toolchain.toml`
  at the first build

```sh
git clone https://github.com/birdy90/landOfBooks.git
cd landOfBooks
. ./env.sh
flutter pub get
flutter build macos --release     # build/macos/Build/Products/Release/LandOfBooks.app
```

On Linux and Windows the same Flutter and rustup are needed, and Python 3.

- Linux: `clang cmake ninja-build pkg-config libgtk-3-dev libbz2-dev zlib1g-dev`, then
  `flutter build linux --release`
- Windows: Visual Studio with C++ (it brings CMake and vcpkg; set `VCPKG_ROOT` if it is
  not set), then `flutter build windows --release`

`script/build_native.py` builds everything there that is not Flutter. A tag like `v0.1.0`
makes GitHub Actions build all three and publish a release.

The first build downloads the Rust crates, PDFium, which every build checks against its
checksum, and the sources of libarchive, which it checks and compiles. These steps need
the network; later builds do not. `script/install.sh` builds the app and puts it into
`/Applications`.

    flutter analyze lib test
    cargo build --release --manifest-path rust/Cargo.toml   # the core the Flutter tests load
    flutter test
    cargo test --release --manifest-path rust/Cargo.toml
    flutter_rust_bridge_codegen generate # after a change in rust/src/api

The last command needs `cargo install flutter_rust_bridge_codegen` with the version in
`pubspec.yaml`.

The toolchains may also live inside the project, so that nothing is installed globally:
if there is a `.tools/` folder, `env.sh` uses only what is in it. Put the Flutter SDK
into `.tools/flutter`, create the folder, source `env.sh`, and install rustup; it goes
into `.tools/` as well.

| Folder | What is in it |
| --- | --- |
| `lib/app`, `lib/gallery`, `lib/reader`, `lib/ui` | the interface |
| `lib/dev` | runs through the app by itself, for checks by hand |
| `rust/src` | formats, styles, hyphenation, library |
| `macos/Runner` | window, menus, gestures, Look Up, file access |
| `lib/core/desktop.dart`, `linux`, `windows` | the same for Linux and Windows |
| `samples` | small books made for checks; the PDF opens with the password `book` |
| `script` | build, install, samples, launch time |

`python3 script/measure_startup.py 5` measures the launch time. The screen must be
unlocked, because macOS draws nothing behind the lock.

## Data

On Linux everything is in `~/.local/share/landofbooks`, on Windows in
`%APPDATA%\\LandOfBooks`. On macOS it is in the app's container:

    ~/Library/Containers/local.landofbooks.reader/Data/Library/Application Support/local.landofbooks.reader/

- `library.sqlite`: books, places, tabs, settings, and permission to open the files
- `covers/`: small pictures for the gallery, also the ones chosen by hand
- `wallpaper/`: a copy of the picture chosen as the wallpaper

The contents of books are never changed; the library remembers where they are. Files are
moved only by the actions above and to the Trash. The app has no
network permission. Passwords of PDF files are not saved.

**Reset:** quit the app and move that folder to the Trash. The app begins with an empty
library, and the books themselves are not touched. To go back, quit and put it back.

## Signing on macOS

The app is signed only for this Mac ("Sign to Run Locally"), without a certificate. macOS
finds the container and the saved permissions by the identifier
`local.landofbooks.reader`, so they stay after a new build. Do not change it. If macOS ever
asks for access again after an update, sign with a free Apple Development certificate:
add an Apple ID in Xcode, Settings, Accounts, and choose the team for the Runner target.

The fonts Literata and OpenDyslexic come with the app, under the SIL Open Font License; the
license texts are next to them in `assets/fonts`.

## Known limits

- DOC, RTF and TXT: DOC gives the text only, RTF also bold and italics; pictures, tables and
  footnotes are lost. DOCX is not supported.
- Footnotes of MOBI and AZW3 books are followed as links, without a small window.
- PDF: links inside pages, forms and the file's own annotations do not work.
- Reflowed text is guessed from the places of the words: pictures, tables and footnote
  layout are lost, and it has no notes. Scans without a text layer cannot be reflowed.
- MOBI and AZW3 protected by DRM cannot be opened. Of their styles only the basic ones are
  used.
- CBR is read with libarchive, which may not open every RAR archive.
- EPUB with fixed pages: no scripts, sound or video. Of SVG only the pictures are shown.
- EPUB with flowing text: no scripts, sound or video. Rare CSS such as grids is simplified.
- Page numbers of flowing text are estimates (`~`) until the book is counted. This happens
  once for each text size and window size.
- Books that were not used for five minutes, or are behind two newer ones, are closed in
  the background. They open again at the same place, but a selection is lost. A PDF with a
  password stays open until its tab is closed.

## License

[PolyForm Strict 1.0.0](LICENSE): the source may be read, built and used for
noncommercial purposes; no commercial use, no distribution, no changed or derived works.
Work by others is listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
