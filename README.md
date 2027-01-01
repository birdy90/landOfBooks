<div align="center">

<img src="docs/readme/icon.svg" width="112" alt="">

# LandOfBooks

**A quiet place to read.**

A minimal, source available book reader for macOS, Windows and Linux.<br>
It works fully offline and opens straight to the page you left.

[**Download**](https://github.com/birdy90/landOfBooks/releases/latest) &nbsp;·&nbsp; [Website](https://landofbooks.bederdinov.me) &nbsp;·&nbsp; [Documentation](https://landofbooks.bederdinov.me/docs.html)

`PDF` `DjVu` `EPUB` `FB2` `MOBI` `AZW3` `CBZ` `CBR` `TXT` `RTF` `DOC`

</div>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/readme/gallery-dark.webp">
  <img src="docs/readme/gallery-light.webp" alt="The gallery: books with their covers and groups" width="100%">
</picture>


<table>
<tr>
<td width="50%" valign="top">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/readme/reading-dark.webp">
  <img src="docs/readme/reading-light.webp" alt="The page, and nothing else" width="100%">
</picture>

**The page, and nothing else**<br>
Turn pages one by one, or scroll continuously, chosen for each book. Controls appear when you need them and leave when you don’t.

</td>
<td width="50%" valign="top">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/readme/settings-dark.webp">
  <img src="docs/readme/settings-light.webp" alt="Set it the way you read" width="100%">
</picture>

**Set it the way you read**<br>
Text size, spacing, margins and hyphenation. Literata, OpenDyslexic or any font on your computer. Six backgrounds, from white to black.

</td>
</tr>
<tr>
<td width="50%" valign="top">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/readme/search-dark.webp">
  <img src="docs/readme/search-light.webp" alt="Find that line again" width="100%">
</picture>

**Find that line again**<br>
In English and Russian, search finds other forms of a word too. Bookmarks and notes live in the same sidebar.

</td>
<td width="50%" valign="top">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/readme/split-dark.webp">
  <img src="docs/readme/split-light.webp" alt="Two places at once" width="100%">
</picture>

**Two places at once**<br>
Drag a tab to one side to read two books together, or open a second view of the same book.

</td>
</tr>
</table>

## The rest of the shelf

- **Groups**, also nested ones. Make them from a book's menu or by dragging books onto them.
- **Reading progress** by drag and drop between the started, unread and read books.
- **A watched folder**: new books in it are added while the app runs, at launch and each time you come back. The app can also move all books into it and match its subfolders to your groups.
- **Removed and missing books** have their own page, where they can be restored, found again, moved to the Trash or forgotten.
- **Crop and reflow** for PDF and DjVu: cut the margins off, or fit the text to the window.
- **Wallpaper**: one of several drawn patterns, or a picture of your own.
- **Private**: no account and no network permission. Book contents are never changed, and files stay where they are unless you ask the app to move them.
- **Fast core**: the interface is Flutter (Impeller); parsing, styles, PDF and DjVu rendering, covers and the library are in Rust, connected with flutter_rust_bridge.

## Download

Ready builds are on the [releases page](https://github.com/birdy90/landOfBooks/releases/latest). FB2 books may also be zipped, and DOC means Word 97–2004.

| System | Requirements | Packages |
| --- | --- | --- |
| **macOS** | macOS 13 or later, Apple silicon | zip |
| **Windows** | x64 | zip |
| **Linux** | x64 | deb, rpm, AppImage, tar.gz |

The apps are not signed, so your system warns you the first time. The app is made for the Mac first; the Linux and Windows ones are newer.

## More

<details>
<summary><b>Install on macOS from the sources</b></summary>
<br>

script/install.sh

builds the app and puts it into `/Applications`. It asks a running copy to quit,
replaces only an earlier LandOfBooks, and stops if something else has that name. The
library, the places in books and the access to files stay. `script/install.sh FOLDER`
installs into another folder.

</details>

<details>
<summary><b>Build</b></summary>
<br>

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

</details>

<details>
<summary><b>Where the data is, and how to reset</b></summary>
<br>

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

</details>

<details>
<summary><b>Signing on macOS</b></summary>
<br>

The app is signed only for this Mac ("Sign to Run Locally"), without a certificate. macOS
finds the container and the saved permissions by the identifier
`local.landofbooks.reader`, so they stay after a new build. Do not change it. If macOS ever
asks for access again after an update, sign with a free Apple Development certificate:
add an Apple ID in Xcode, Settings, Accounts, and choose the team for the Runner target.

The fonts Literata and OpenDyslexic come with the app, under the SIL Open Font License; the
license texts are next to them in `assets/fonts`.

</details>

<details>
<summary><b>Known limits</b></summary>
<br>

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

</details>

## License

[PolyForm Strict 1.0.0](LICENSE): the source may be read, built and used for
noncommercial purposes; no commercial use, no distribution, no changed or derived works.
Work by others is listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
