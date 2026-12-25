#!/usr/bin/env python3
"""Measure launch time of the release build, warm and cold.

"Cold" drops the app's own files from the disk cache before each launch and checks
that they are gone. System frameworks stay cached, so a launch right after a reboot
can be slower. Times come from the app: kernel process start to the first frame.
"""
import ctypes, mmap, os, statistics, subprocess, sys, time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
APP = f"{ROOT}/build/macos/Build/Products/Release/LandOfBooks.app"
ID = "local.landofbooks.reader"
# measure_startup.py [runs] [library]; without a library, the user's own.
RUNS = int(sys.argv[1]) if len(sys.argv) > 1 else 10
LIBRARY = sys.argv[2] if len(sys.argv) > 2 else ""
CSV = os.path.expanduser(
    f"~/Library/Containers/{ID}/Data/Library/Application Support/{ID}/{LIBRARY}/startup.csv")

libc = ctypes.CDLL(None, use_errno=True)
libc.mmap.restype = ctypes.c_void_p
libc.mmap.argtypes = [ctypes.c_void_p, ctypes.c_size_t] + [ctypes.c_int] * 3 + [ctypes.c_longlong]
for f in (libc.msync, libc.mincore, libc.munmap):
    f.argtypes = [ctypes.c_void_p, ctypes.c_size_t, ctypes.c_void_p][: 3 if f is libc.mincore else 2]
libc.msync.argtypes = [ctypes.c_void_p, ctypes.c_size_t, ctypes.c_int]


def evict(path):
    """Drop a file from the cache. Returns (pages still resident, all pages)."""
    size = os.path.getsize(path)
    if not size:
        return 0, 0
    fd = os.open(path, os.O_RDONLY)
    addr = libc.mmap(None, size, mmap.PROT_READ, mmap.MAP_SHARED, fd, 0)
    MS_INVALIDATE = 2
    libc.msync(addr, size, MS_INVALIDATE)
    pages = -(-size // mmap.PAGESIZE)
    vec = (ctypes.c_ubyte * pages)()
    libc.mincore(addr, size, vec)
    libc.munmap(addr, size)
    os.close(fd)
    return sum(v & 1 for v in vec), pages


def launch():
    before = os.path.getsize(CSV) if os.path.exists(CSV) else 0
    subprocess.run(["open", "-n", "-W", "-a", APP, "--args", "--measure-startup", f"--library={LIBRARY}"], check=True)
    with open(CSV) as f:
        f.seek(before)
        return [float(x) for x in f.read().split()[-1].split(",")]


def series(name, prepare):
    rows = []
    for _ in range(RUNS):
        prepare()
        rows.append(launch())
        time.sleep(0.4)
    for i, what in enumerate(["first frame ready", "first frame on screen", "library and book open"]):
        v = [r[i] for r in rows]
        print(f"{name:5} {what:22} median {statistics.median(v):6.1f}  range {min(v):.1f}-{max(v):.1f} ms  n={len(v)}")


def cold():
    left = total = 0
    for d, _, files in os.walk(APP):
        for f in files:
            p = os.path.join(d, f)
            if not os.path.islink(p):
                a, b = evict(p)
                left, total = left + a, total + b
    if left > total * 0.02:
        print(f"warning: {left} of {total} pages stayed cached")


print("screen after launch:", {0: "gallery", 1: "page of the last book", 2: "page was late"}[int(launch()[3])])
series("warm", lambda: None)
series("cold", cold)
