LandOfBooks, a quiet, offline reader for PDF, DjVu, EPUB, FB2, MOBI, AZW3, comics (CBZ,
CBR), TXT, RTF and DOC.

The apps are **not signed**, so your system warns about them the first time.

| System | File | How to start |
| --- | --- | --- |
| macOS 13 or later, Apple silicon | `LandOfBooks-macos-arm64.zip` | Unpack and move the app to Applications. Open it once, then allow it in System Settings → Privacy & Security → **Open Anyway**. |
| Windows 10 or later, x64 | `LandOfBooks-windows-x64.zip` | Unpack the whole folder and run `landofbooks.exe`. If SmartScreen stops it, choose **More info → Run anyway**. |
| Linux x64 with GTK 3 (Ubuntu 22.04 or newer) | `LandOfBooks-linux-x64.tar.gz` | Unpack and run `./landofbooks`. `./install.sh` adds it to the application menu. |

The Linux and Windows apps are new and have had much less use than the macOS one. On them
there is no menu bar (the shortcuts use Ctrl, F11 is full screen), no dictionary Look Up,
and a book that is renamed or moved has to be located again.

`SHA256SUMS.txt` has the checksums of the files.

License: [PolyForm Strict 1.0.0](https://github.com/birdy90/landOfBooks/blob/main/LICENSE). The licenses of the libraries inside are
in the `licenses` folder of each app.
