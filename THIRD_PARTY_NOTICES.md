# Third-party notices

LandOfBooks contains work by others. The [LICENSE](LICENSE) of LandOfBooks does not
apply to it: each part stays under its own license.

## Hyphenation patterns

`rust/assets/hyphenation/` holds dictionaries compiled into a binary form by the
[`hyphenation`](https://github.com/tapeinosyne/hyphenation) crate 0.8.4 (Apache-2.0 or
MIT) from the [`hyph-utf8`](https://github.com/hyphenation/tex-hyphen) patterns. The
files are not the originals; the originals are at the links below.

### Russian (`ru.standard.bincode`)

Copyright (C) 1999-2003 Alexander I. Lebedev.

Licensed under the [LaTeX Project Public License](https://latex-project.org/lppl/),
version 1.2 or later. Original:
[`hyph-ru.tex`](https://github.com/hyphenation/tex-hyphen/blob/master/hyph-utf8/tex/generic/hyph-utf8/patterns/tex/hyph-ru.tex).

### American English (`en-us.standard.bincode`)

Copyright (C) 1990, 2004, 2005 Gerard D.C. Kuiken.

Copying and distribution of this file, with or without modification, are permitted in
any medium without royalty provided the copyright notice and this notice are preserved.

Original:
[`hyph-en-us.tex`](https://github.com/hyphenation/tex-hyphen/blob/master/hyph-utf8/tex/generic/hyph-utf8/patterns/tex/hyph-en-us.tex).

## Literata

Copyright 2017 The Literata Project Authors (https://github.com/googlefonts/literata).

SIL Open Font License 1.1, full text in
[`assets/fonts/literata/OFL.txt`](assets/fonts/literata/OFL.txt). The font is in the app,
on the landing page (`site/assets/fonts/`) and, scrambled as EPUB files do it, inside
`samples/style-check.epub`.

## OpenDyslexic

Copyright (c) 2019-07-29, Abbie Gonzalez (https://abbiecod.es), with Reserved Font Name
OpenDyslexic.

SIL Open Font License 1.1, full text in
[`assets/fonts/opendyslexic/OFL.txt`](assets/fonts/opendyslexic/OFL.txt).

## PDFium

The build downloads PDFium (the build without JavaScript) from
[pdfium-binaries](https://github.com/bblanchon/pdfium-binaries), copyright Benoit
Blanchon, MIT license. PDFium itself is under a BSD-style license and contains other
libraries, each with its own. All license texts arrive with the download, in
`vendor/pdfium/LICENSE` and `vendor/pdfium/licenses/`, and the build copies them into the
app, to `Contents/Resources/licenses/pdfium/`.

## libarchive

The build downloads the sources of [libarchive](https://libarchive.org) and links it into
the app, to read CBZ and CBR files. It is under a BSD-style license, copyright Tim Kientzle
and others. The full text arrives with the download, in `vendor/libarchive/COPYING`, and
the build copies it into the app, to `Contents/Resources/licenses/libarchive.txt`.

## zlib, bzip2 and the Visual C++ runtime (Windows)

The Windows build links [zlib](https://zlib.net) (zlib license) and
[bzip2](https://sourceware.org/bzip2/) (BSD-style license) into libarchive; their texts are
in `licenses/zlib.txt` and `licenses/bzip2.txt`. It also carries the Microsoft Visual C++
runtime files, under Microsoft's terms for redistributable code. The Linux packages also
carry the bzip2 library of Ubuntu, under the same license. Otherwise zlib and bzip2 are
the system's own on macOS and Linux.

## Snowball stemmers

Word search uses [`rust-stemmers`](https://github.com/CurrySoftware/rust-stemmers)
(MIT, copyright (c) 2017 Jakob Demler), made from the
[Snowball](https://github.com/snowballstem/snowball) algorithms (BSD-3-Clause, copyright
(c) 2001 Dr Martin Porter, 2004-2005 Richard Boulton and later contributors).

## Libraries

The Rust crates are listed in `rust/Cargo.lock` and the Dart packages in `pubspec.lock`.
They are under MIT, Apache-2.0, BSD, MPL-2.0, Unicode, zlib and similar licenses. The
MPL-2.0 ones, among them `stylo`, `selectors` and `cssparser`, are used unchanged; their
source is on [crates.io](https://crates.io).

This file does not repeat the license text of every Rust crate. A built application that
is given to others has to come with those texts too.
