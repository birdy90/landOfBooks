"""Makes samples/fixed-check.epub: a small book with pages of a fixed size."""

import struct
import zipfile
import zlib
from pathlib import Path

OUT = Path(__file__).parent.parent / "samples" / "fixed-check.epub"


def png(width, height, color):
    rows = b"".join(
        b"\0" + b"".join(bytes(color(x / width, y / height)) for x in range(width))
        for y in range(height)
    )
    chunk = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    head = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", head) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")


def hills(x, y):
    if (x - 0.7) ** 2 * 0.64 + (y - 0.25) ** 2 < 0.006:
        return 242, 200, 121
    if y > 0.75 - 0.2 * abs(((x * 2) % 1) - 0.5):
        return 47, 114, 103
    return 200 - int(60 * y), 225 - int(30 * y), 230


def page(size, body, css=""):
    w, h = size
    return f"""<?xml version="1.0" encoding="utf-8"?>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:xlink="http://www.w3.org/1999/xlink"><head>
<title>Page</title><meta name="viewport" content="width={w}, height={h}"/>
<link rel="stylesheet" type="text/css" href="fixed.css"/><style>{css}</style></head>
<body style="width:{w}px;height:{h}px">{body}</body></html>"""


CSS = """
body { margin: 0; font-family: sans-serif; }
p { margin: 0; position: absolute; }
.title { left: 60px; top: 60px; width: 680px; font-size: 54px; font-weight: bold; line-height: 1.1; }
.box { position: absolute; background: #F2E6CF; border: 3px solid #A0522D; border-radius: 16px; }
"""
P = (800, 1000)
PAGES = [
    page(P, '<svg width="100%" height="100%" viewBox="0 0 400 500"><image width="400" height="500" xlink:href="hills.png"/></svg>'
            '<p class="title" style="color:#163D3B">Fixed Pages</p>'),
    page(P, '<p class="title">Every line has its place</p>'
            '<p style="left:60px; top:240px; width:300px; font-size:22px; line-height:1.5">This column is 300 pixels wide and begins at 240 pixels from the top. Its lines must end before the middle of the page.</p>'
            '<p style="left:440px; top:240px; width:300px; font-size:22px; line-height:1.5; text-align:right">This one stands on the right and is set to the right edge.</p>'
            '<p style="right:60px; bottom:40px; font-size:20px">Right bottom corner</p>'
            '<p style="left:60px; bottom:40px; font-size:20px; white-space:nowrap">Left bottom corner</p>'
            '<p style="left:300px; top:640px; font-size:40px; transform:rotate(-12deg)">Turned text</p>'
            '<p style="left:60px; top:800px; font-size:22px">Go to <a href="p4.xhtml">the last page</a>.</p>'),
    page(P, '<img src="hills.png" style="position:absolute; left:100px; top:100px; width:600px; height:400px" alt=""/>'
            '<div class="box" style="left:100px; top:560px; width:560px; height:260px; padding:20px">'
            '<h2 style="margin:0 0 10px; font-size:30px">A box</h2>'
            '<div style="font-size:20px">The text lies in a frame 260 pixels high, below the picture.</div>'
            '<p style="right:20px; bottom:20px; font-size:18px; color:#A0522D">inside the box</p></div>'
            '<a href="p1.xhtml#top" style="position:absolute; left:100px; top:100px; width:600px; height:400px"></a>'),
    page((1600, 1000), '<div style="position:relative; width:1600px; height:1000px">'
            '<img src="hills.png" style="width:100%; height:100%" alt=""/>'
            '<p class="title" style="top:800px; color:white">A wide page</p></div>'),
    page(P, '<p class="title">The last page</p>', "body { background: #225A53 } .title { color: #F8EFDD }"),
]
names = [f"p{i}.xhtml" for i in range(len(PAGES))]
manifest = "".join(f'<item id="p{i}" href="{n}" media-type="application/xhtml+xml"/>' for i, n in enumerate(names))
spine = "".join(f'<itemref idref="p{i}"/>' for i in range(len(names)))
toc = "".join(f'<li><a href="{names[i]}">{t}</a></li>' for i, t in [(0, "Cover"), (1, "Lines"), (2, "Picture and Box"), (3, "Wide")])
files = {
    "META-INF/container.xml": '<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="OPS/book.opf" media-type="application/oebps-package+xml"/></rootfiles></container>',
    "OPS/book.opf": f"""<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
<dc:identifier id="id">fixed-check</dc:identifier><dc:title>Fixed Check</dc:title><dc:language>en</dc:language><dc:creator>LandOfBooks</dc:creator>
<meta property="dcterms:modified">2026-01-01T00:00:00Z</meta><meta property="rendition:layout">pre-paginated</meta></metadata>
<manifest><item id="nav" href="nav.xhtml" properties="nav" media-type="application/xhtml+xml"/><item id="css" href="fixed.css" media-type="text/css"/><item id="hills" href="hills.png" media-type="image/png" properties="cover-image"/>{manifest}</manifest><spine>{spine}</spine></package>""",
    "OPS/nav.xhtml": f'<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><head><title>Contents</title></head><body><nav epub:type="toc"><ol>{toc}</ol></nav></body></html>',
    "OPS/fixed.css": CSS,
    "OPS/hills.png": png(400, 500, hills),
}
files |= {f"OPS/{n}": p for n, p in zip(names, PAGES)}
with zipfile.ZipFile(OUT, "w", zipfile.ZIP_DEFLATED) as z:
    z.writestr("mimetype", "application/epub+zip", zipfile.ZIP_STORED)
    for name, data in files.items():
        z.writestr(name, data)
print(OUT)
