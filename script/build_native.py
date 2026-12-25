#!/usr/bin/env python3
"""Build what the app needs besides Flutter on Linux and Windows. CMake runs this.

Usage: build_native.py OUTPUT_FOLDER

Fetches the pinned PDFium and libarchive, builds libarchive and the Rust core, and puts
the libraries into OUTPUT_FOLDER/lib and the license texts into OUTPUT_FOLDER/licenses.
macOS has its own scripts, see build_rust.sh.
"""
import hashlib
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import urllib.request

root = pathlib.Path(__file__).resolve().parent.parent
vendor = root / "vendor"
is_windows = sys.platform == "win32"
system = "windows" if is_windows else "linux"

# The same release as for macOS, see fetch_pdfium.sh: move them together.
PDFIUM = "8230"
PDFIUM_SUMS = {
    "linux": "c6574db9540041abed514ec5ab51a764a281b9c36bee764b81397ac39ead63a8",
    "windows": "87e9e231c61305fb571cd18e2fa19f9d95a2f3604bd2214a82153da9bfaebdfa",
}


def run(*command, **options):
    subprocess.run([str(c) for c in command], check=True, **options)


def fetch(url, sum, folder):
    """Download a .tgz or .tar.gz, check it and unpack it into the folder."""
    archive = pathlib.Path(folder) / "download.tar.gz"
    urllib.request.urlretrieve(url, archive)
    if hashlib.sha256(archive.read_bytes()).hexdigest() != sum:
        sys.exit(f"error: {url} is not the expected file")
    with tarfile.open(archive) as tar:
        tar.extractall(folder, filter="data")


def is_current(folder, version):
    stamp = folder / "VERSION"
    return stamp.is_file() and stamp.read_text().strip() == version


def pdfium():
    folder = vendor / f"pdfium-{system}"
    version = f"{PDFIUM} {PDFIUM_SUMS[system]}"
    if not is_current(folder, version):
        arch = "win-x64" if is_windows else "linux-x64"
        url = ("https://github.com/bblanchon/pdfium-binaries/releases/download/"
               f"chromium/{PDFIUM}/pdfium-{arch}.tgz")
        with tempfile.TemporaryDirectory() as tmp:
            fetch(url, PDFIUM_SUMS[system], tmp)
            tmp = pathlib.Path(tmp)
            shutil.rmtree(folder, ignore_errors=True)
            folder.mkdir(parents=True)
            shutil.copy(tmp / ("bin/pdfium.dll" if is_windows else "lib/libpdfium.so"), folder)
            shutil.copy(tmp / "LICENSE", folder)
            shutil.copytree(tmp / "licenses", folder / "licenses")
        (folder / "VERSION").write_text(version)
    return folder


def libarchive():
    # One version and checksum for all systems.
    script = (root / "script" / "fetch_libarchive.sh").read_text()
    version = re.search(r"^version=(\S+)$", script, re.M).group(1)
    sum = re.search(r"^sum=(\S+)$", script, re.M).group(1)
    folder = vendor / f"libarchive-{system}"
    if is_current(folder, version):
        return folder
    url = (f"https://github.com/libarchive/libarchive/releases/download/v{version}/"
           f"libarchive-{version}.tar.gz")
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as tmp:
        fetch(url, sum, tmp)
        source = pathlib.Path(tmp) / f"libarchive-{version}"
        shutil.rmtree(folder, ignore_errors=True)
        folder.mkdir(parents=True)
        (build_on_windows if is_windows else build_on_linux)(source, folder)
        shutil.copy(source / "COPYING", folder)
    (folder / "VERSION").write_text(version)
    return folder


def build_on_linux(source, folder):
    """Needs a C compiler, make, and the development files of zlib and bzip2."""
    run("./configure", "--quiet", "--enable-static", "--disable-shared",
        "--disable-bsdtar", "--disable-bsdcat", "--disable-bsdcpio", "--disable-bsdunzip",
        "--disable-acl", "--disable-xattr",
        "--without-lzma", "--without-zstd", "--without-lz4", "--without-libb2",
        "--without-openssl", "--without-nettle", "--without-mbedtls", "--without-xml2",
        "--without-expat",
        f"CFLAGS=-O2 -fPIC -ffile-prefix-map={source.parent}=.", cwd=source)
    run("make", f"-j{os.cpu_count()}", "libarchive.la", cwd=source)
    shutil.copy(source / ".libs" / "libarchive.a", folder)


def build_on_windows(source, folder):
    """Needs Visual Studio with C++, CMake and vcpkg (for zlib and bzip2)."""
    vcpkg = pathlib.Path(os.environ.get("VCPKG_ROOT") or os.environ["VCPKG_INSTALLATION_ROOT"])
    triplet = "x64-windows-static-md"
    # Its own folder, so that vcpkg does not take the project for a manifest.
    run(vcpkg / "vcpkg.exe", "install", f"zlib:{triplet}", f"bzip2:{triplet}", cwd=vcpkg)
    off = ["ACL", "BZip2_DEBUG", "CAT", "CPIO", "EXPAT", "ICONV", "LIBB2", "LIBXML2", "LZ4",
           "LZMA", "MBEDTLS", "NETTLE", "OPENSSL", "PCRE2POSIX", "PCREPOSIX", "TAR", "TEST",
           "UNZIP", "WERROR", "XATTR", "ZSTD"]
    run("cmake", "-S", source, "-B", source / "out", "-A", "x64",
        f"-DCMAKE_TOOLCHAIN_FILE={vcpkg / 'scripts/buildsystems/vcpkg.cmake'}",
        f"-DVCPKG_TARGET_TRIPLET={triplet}", "-DBUILD_SHARED_LIBS=OFF",
        *[f"-DENABLE_{name}=OFF" for name in off])
    run("cmake", "--build", source / "out", "--config", "Release", "--target", "archive_static")
    built = next((source / "out").rglob("archive*.lib"))
    shutil.copy(built, folder / "archive.lib")
    installed = vcpkg / "installed" / triplet
    libraries = list((installed / "lib").glob("*.lib"))
    for library in libraries:
        shutil.copy(library, folder)
    for port in ("zlib", "bzip2"):
        shutil.copy(installed / "share" / port / "copyright", folder / f"{port}.txt")


def main():
    out = pathlib.Path(sys.argv[1]).resolve()
    pdf = pdfium()
    archive = libarchive()

    environment = dict(os.environ)
    environment["RUSTFLAGS"] = f"--remap-path-prefix={root}=."
    run("cargo", "build", "--release", "--locked", "--lib",
        "--manifest-path", root / "rust" / "Cargo.toml",
        "--target-dir", root / "rust" / "target", env=environment, cwd=root)

    shutil.rmtree(out, ignore_errors=True)
    lib = out / "lib"
    notices = out / "licenses"
    lib.mkdir(parents=True)
    notices.mkdir()
    core = "landofbooks_core.dll" if is_windows else "liblandofbooks_core.so"
    shutil.copy(root / "rust" / "target" / "release" / core, lib)
    shutil.copy(pdf / ("pdfium.dll" if is_windows else "libpdfium.so"), lib)

    for name in ("LICENSE", "THIRD_PARTY_NOTICES.md"):
        shutil.copy(root / name, notices)
    shutil.copytree(pdf / "licenses", notices / "pdfium")
    shutil.copy(pdf / "LICENSE", notices / "pdfium")
    shutil.copy(archive / "COPYING", notices / "libarchive.txt")
    for text in archive.glob("*.txt"):
        shutil.copy(text, notices)
    run(sys.executable, root / "script" / "rust_licenses.py", notices / "rust-crates.txt")


main()
