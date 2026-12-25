LandOfBooks, a quiet, offline reader for PDF, DjVu, EPUB, FB2, MOBI, AZW3, comics (CBZ,
CBR), TXT, RTF and DOC.

New in 0.2.0:

- **Groups.** Books can be put into groups and groups into groups, by the menu or by
  dragging. A group is kept in the app's library and moves no file.
- **The books folder** can gather books from elsewhere, have subfolders that match the
  groups, be flattened again, or have its groups reset.
- Dragging a book between the parts of the gallery changes its progress.
- A new tab opens on the left, and **+** shows the gallery.

The apps are **not signed**, so your system warns about them the first time.

| System | File | How to start |
| --- | --- | --- |
| macOS 13 or later, Apple silicon | `LandOfBooks-macos-arm64.zip` | Unpack and move the app to Applications. Open it once, then allow it in System Settings → Privacy & Security → **Open Anyway**. |
| Windows 10 or later, x64 | `LandOfBooks-windows-x64.zip` | Unpack the whole folder and run `landofbooks.exe`. If SmartScreen stops it, choose **More info → Run anyway**. |
| Debian 12+, Ubuntu 22.04+, Mint 21+ (x64) | `landofbooks_VERSION_amd64.deb` | `sudo apt install ./landofbooks_VERSION_amd64.deb` |
| Fedora, openSUSE Tumbleweed (x64) | `landofbooks-VERSION-1.x86_64.rpm` | `sudo dnf install ./landofbooks-VERSION-1.x86_64.rpm` (openSUSE: `sudo zypper install`) |
| Other Linux x64 with GTK 3, OpenGL ES (EGL) and glibc 2.35+ | `LandOfBooks-VERSION-x86_64.AppImage` | `chmod +x` the file and run it. |
| The same, without a package | `LandOfBooks-linux-x64.tar.gz` | Unpack and run `./landofbooks`. `./install.sh` adds it to the application menu. |

The Linux and Windows apps are new and have had much less use than the macOS one. On them
there is no menu bar (the shortcuts use Ctrl, F11 is full screen), no dictionary Look Up,
and a book that is renamed or moved has to be located again.

`SHA256SUMS.txt` has the checksums of the files.

License: [PolyForm Strict 1.0.0](https://github.com/birdy90/landOfBooks/blob/main/LICENSE). The licenses of the libraries inside are
in the `licenses` folder of each app.
