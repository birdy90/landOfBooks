LandOfBooks, a quiet, offline reader for PDF, DjVu, EPUB, FB2, MOBI, AZW3, comics (CBZ,
CBR), TXT, RTF and DOC.

New in 0.3.0:

- **Settings** are sorted into General, Library, Display and Wallpaper, with clearer names.
- **Gallery.** Covers can be made bigger or smaller, and several books picked at once, by a
  circle on the cover, to move them to a group or remove them.
- **Reading.** Pages also turn up and down, fit to width stays fitted, the status bar can be
  hidden, and closing a tab can lead back to the gallery.
- **Notes** in PDF, DjVu and comics can be rectangles, and Cmd/Ctrl+Enter closes a note.
- Zoomed pages can be dragged with the mouse (a setting), a third click selects the
  paragraph, and a button fits the page to the width.
- The books folder is looked through again when you come back to the app.

The apps are **not signed**, so your system warns about them the first time.

| System | File | How to start |
| --- | --- | --- |
| macOS 13 or later, Apple silicon | `LandOfBooks-macos-arm64.zip` | Unpack and move the app to Applications. Open it once, then allow it in System Settings → Privacy & Security → **Open Anyway**. |
| Windows 10 or later, x64 | `LandOfBooks-windows-x64.zip` | Unpack the whole folder and run `landofbooks.exe`. If SmartScreen stops it, choose **More info → Run anyway**. |
| Debian 12+, Ubuntu 22.04+, Mint 21+ (x64) | `LandOfBooks-linux-x64.deb` | `sudo apt install ./LandOfBooks-linux-x64.deb` |
| Fedora, openSUSE Tumbleweed (x64) | `LandOfBooks-linux-x64.rpm` | `sudo dnf install ./LandOfBooks-linux-x64.rpm` (openSUSE: `sudo zypper install`) |
| Other Linux x64 with GTK 3, OpenGL ES (EGL) and glibc 2.35+ | `LandOfBooks-linux-x64.AppImage` | `chmod +x` the file and run it. |
| The same, without a package | `LandOfBooks-linux-x64.tar.gz` | Unpack and run `./landofbooks`. `./install.sh` adds it to the application menu. |

The Linux and Windows apps are new and have had much less use than the macOS one. On them
there is no menu bar (the shortcuts use Ctrl, F11 is full screen), no dictionary Look Up,
and a book that is renamed or moved has to be located again.

`SHA256SUMS.txt` has the checksums of the files.

License: [PolyForm Strict 1.0.0](https://github.com/birdy90/landOfBooks/blob/main/LICENSE). The licenses of the libraries inside are
in the `licenses` folder of each app.
