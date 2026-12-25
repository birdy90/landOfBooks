#!/usr/bin/env python3
"""Makes samples/style-check.epub: one small book with every style the reader supports."""
import hashlib, struct, zipfile, zlib
from pathlib import Path

root = Path(__file__).resolve().parent.parent
ID = "urn:uuid:5f1c6f0a-3b52-4c52-9c0e-2f9d4d3b7a11"


def png(w, h, pixel):
    rows = b"".join(b"\0" + bytes(v for x in range(w) for v in pixel(x, y)) for y in range(h))
    chunk = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    head = struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", head) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")


def hill(x, y):
    top = 110 - abs(x - 90) * 0.8
    return (74, 124, 89) if y > 125 else (120, 134, 156) if y > top else (214, 228, 240)


def xor(data, key, n):
    return bytes(b ^ key[i % len(key)] for i, b in enumerate(data[:n])) + data[n:]


css = """
@font-face { font-family: "Idpf Face"; src: url(fonts/idpf.ttf) }
@font-face { font-family: 'Adobe Face'; src: url("fonts/adobe.ttf") format("truetype"); }
@font-face { font-family: Remote; src: url(https://example.com/remote.ttf) }
body { margin: 5%; text-align: justify }
h1 { color: #8b1a1a; text-align: center; border-bottom: 2px solid #8b1a1a; padding-bottom: .3em }
h2 { font-size: 1.2em; clear: both }
p { margin: 0; text-indent: 1.5em }
p.first { text-indent: 0 }
p.first::first-letter { float: left; font-size: 3.2em; line-height: .8; padding-right: .08em; color: #8b1a1a }
span.cap { float: left; font-size: 4.6em; line-height: .8; margin-right: .06em }
.hang { text-indent: -1.5em; margin-left: 1.5em }
.note { border: 1px solid #b08d57; background: #fbf3e0; padding: .8em 1em; margin: 1em 0; border-radius: 6px }
.note p { text-indent: 0; margin: 0 0 .5em }
.inner { border-left: 4px solid #3465a4; padding-left: .8em; color: #1f3d66 }
.night { background: #22303f; color: #f2f2f2; padding: .7em 1em; margin: 1em 0 }
.pale { color: #fafafa }
.navy { color: #000080 }
.half { width: 50%; margin: 1em auto; border: 1px dashed gray; padding: .5em }
.left { float: left; margin: .3em 1em .3em 0; width: 9em }
.right { float: right; margin: .3em 0 .3em 1em; width: 40% }
.right p { text-indent: 0; font-size: .8em; text-align: center }
.sidebar { float: right; width: 11em; background: #e8eef5; padding: .6em; margin-left: 1em; font-size: .85em }
.sidebar p { text-indent: 0; text-align: left }
table { border-collapse: collapse; margin: 1em auto }
td, th { border: 1px solid #999; padding: .3em .6em }
th { background: #dfe7ef }
.num { text-align: right }
.cols { column-count: 2; column-gap: 2em }
.idpf { font-family: "Idpf Face", serif }
.adobe { font-family: 'Adobe Face', serif }
.icon { height: 1em; vertical-align: middle }
.q::before { content: "\\2014\\00A0" }
hr.short { width: 30%; border: 0; border-top: 3px double #8b1a1a; margin: 1em auto }
.hidden { display: none }
sup a { text-decoration: none }
"""

long = ("The path went up between the pines, and nobody spoke until the lake opened below them, wide and still, "
        "with the mountain standing on its head in the water. ")
cyr = ("Тропа поднималась между соснами, и никто не говорил ни слова, пока внизу не открылось озеро, широкое и "
       "неподвижное, с опрокинутой в воду горой. ")

one = f"""
<h1>Styles</h1>
<p class="first">{long * 4}</p>
<p>{cyr * 2}</p>
<p style="text-indent:0"><span class="cap">О</span>днажды утром {cyr * 5}</p>
<p class="hang">Hanging line. {long * 2}</p>
<div class="note"><p>A note with a <b>border</b>, a background and round corners. {long}</p>
<div class="inner"><p>A box inside the box, with a line on the left. {long}</p></div><p>The end of the note.</p></div>
<div class="night"><p>Light text on a dark block. {long}</p></div>
<p class="pale">Almost white text on the page must stay readable.</p>
<p class="navy">Navy text must stay readable at night. <span style="background:#ff0">Marked words</span>, <span style="color:#c00;text-decoration:underline">red underlined words</span>.</p>
<div class="half"><p style="text-indent:0">Half of the column, in the middle, with a dashed border.</p></div>
<hr class="short"/>
<p>Water is H<sub>2</sub>O, and E = mc<sup>2</sup>. A small picture <img class="icon" src="img/hill.png" alt=""/> stands in the line.</p>
<p><img src="img/missing.png" alt="A picture that is not in the book"/></p>
<p><img src="https://example.com/remote.png" alt="A picture from the network"/></p>
<p class="q">A dash comes from the style sheet.</p>
<script>document.write("never shown")</script>
"""

two = f"""
<h1>Around</h1>
<p><img class="left" src="img/hill.png" alt="Hill"/>{long * 5}</p>
<div class="right"><img src="img/hill.png" alt="Hill"/><p>A caption under the picture.</p></div>
<p>{cyr * 6}</p>
<div class="sidebar"><p><b>Aside.</b> A box with text of its own that the main text flows around.</p></div>
<p>{long * 6}</p>
<h2>Columns</h2>
<div class="cols"><p>{long * 3}</p></div>
<h2>Fonts</h2>
<p class="idpf">This line is set in the first font of the book. Эта строка тоже.</p>
<p class="adobe">This line is set in the second font of the book. Эта строка тоже.</p>
<blockquote><p>A quotation keeps to the middle. {long}</p></blockquote>
"""

rows = "".join(f'<tr><td>Row {i}</td><td class="num">{i * 137}</td><td>{long[:60 + i * 3 % 40]}</td></tr>' for i in range(1, 25))
three = f"""
<h1>Tables and lists</h1>
<table><caption>Heights</caption><thead><tr><th>Name</th><th>Height, m</th><th>First climbed</th></tr></thead>
<tbody><tr><td>Elbrus</td><td class="num">5642</td><td>1874</td></tr>
<tr><td>Mont Blanc</td><td class="num">4806</td><td>1786</td></tr>
<tr><td rowspan="2">Two rows</td><td colspan="2">Two columns</td></tr><tr><td class="num">1</td><td>last</td></tr></tbody></table>
<p>{long}</p>
<table border="1">{rows}</table>
<table><tr>{"".join(f"<td>Wide{i}column</td>" for i in range(14))}</tr></table>
<ul><li>First</li><li>Second <ul><li>Inner</li><li>{long}</li></ul></li></ul>
<ol start="3"><li>Third</li><li>Fourth</li></ol>
<ol style="list-style-type:upper-roman"><li>One</li><li>Two</li></ol>
<dl><dt>Term</dt><dd>{long}</dd></dl>
"""

four = f"""
<h1>Links</h1>
<p>A marked note<a epub:type="noteref" href="notes.xhtml#n1">1</a> and a plain number<sup><a id="back2" href="notes.xhtml#n2">2</a></sup>, a note with its number apart<sup><a href="notes.xhtml#n3">[3]</a></sup>, and a hidden one<a epub:type="noteref" href="#h1">*</a>.</p>
<p>{long * 3}</p>
<p>Go to <a href="three.xhtml">the tables</a>, to <a href="two.xhtml#fonts">nowhere in particular</a>, or <a href="https://example.com/">out to the web</a>.</p>
<aside epub:type="footnote" id="h1" class="hidden"><p>A note that the book hides until it is asked for.</p></aside>
"""

notes = f"""
<h1>Notes</h1>
<aside epub:type="footnote" id="n1"><p>The first note, with <i>italics</i>. {long}</p></aside>
<p><a id="n2" href="four.xhtml#back2">2</a> The second note leads back.</p>
<div id="n3"><p>3</p></div><p>The third note has its number in a line of its own.</p>
"""

chapters = {"one": one, "two": two, "three": three, "four": four, "notes": notes}
titles = {"one": "Styles", "two": "Around", "three": "Tables and lists", "four": "Links", "notes": "Notes"}


def page(name, body):
    return f"""<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><head><title>{titles[name]}</title>
<link rel="stylesheet" type="text/css" href="style.css"/></head><body>{body}</body></html>"""


fonts = root / "assets/fonts/literata"
out = root / "samples/style-check.epub"
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    z.writestr("mimetype", "application/epub+zip", zipfile.ZIP_STORED)
    z.writestr("META-INF/container.xml", """<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="OPS/book.opf" media-type="application/oebps-package+xml"/></rootfiles></container>""")
    data = lambda a, f: f'<enc:EncryptedData xmlns:enc="http://www.w3.org/2001/04/xmlenc#"><enc:EncryptionMethod Algorithm="{a}"/><enc:CipherData><enc:CipherReference URI="OPS/fonts/{f}"/></enc:CipherData></enc:EncryptedData>'
    z.writestr("META-INF/encryption.xml", '<?xml version="1.0"?><encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
               + data("http://www.idpf.org/2008/embedding", "idpf.ttf") + data("http://ns.adobe.com/pdf/enc#RC", "adobe.ttf") + "</encryption>")
    items = "".join(f'<item id="{n}" href="{n}.xhtml" media-type="application/xhtml+xml"/>' for n in chapters)
    spine = "".join(f'<itemref idref="{n}"/>' for n in chapters)
    z.writestr("OPS/book.opf", f"""<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="id">{ID}</dc:identifier><dc:title>Style Check</dc:title><dc:creator>LandOfBooks</dc:creator><dc:language>en</dc:language><meta property="dcterms:modified">2026-12-22T00:00:00Z</meta></metadata><manifest>{items}<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/><item id="css" href="style.css" media-type="text/css"/><item id="hill" href="img/hill.png" media-type="image/png"/><item id="f1" href="fonts/idpf.ttf" media-type="font/ttf"/><item id="f2" href="fonts/adobe.ttf" media-type="font/ttf"/></manifest><spine>{spine}</spine></package>""")
    nav = "".join(f'<li><a href="{n}.xhtml">{t}</a></li>' for n, t in titles.items())
    z.writestr("OPS/nav.xhtml", f'<?xml version="1.0"?><html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><head><title>Contents</title></head><body><nav epub:type="toc"><ol>{nav}</ol></nav></body></html>')
    z.writestr("OPS/style.css", css)
    z.writestr("OPS/img/hill.png", png(180, 140, hill))
    italic = (fonts / "Literata-Italic.ttf").read_bytes()
    z.writestr("OPS/fonts/idpf.ttf", xor(italic, hashlib.sha1(ID.encode()).digest(), 1040))
    z.writestr("OPS/fonts/adobe.ttf", xor(italic, bytes.fromhex(ID.split(":")[-1].replace("-", "")), 1024))
    for name, body in chapters.items():
        z.writestr(f"OPS/{name}.xhtml", page(name, body))
print(out)
