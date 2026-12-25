//! MOBI and AZW3 (KF8), Amazon's formats. The book is read into the same blocks as FB2.
//! Books protected by DRM cannot be opened.

use std::collections::{BTreeSet, HashSet};

use anyhow::{bail, Context, Result};
use encoding_rs::{UTF_8, WINDOWS_1252};

use crate::book::{flatten, Chapter, Env};
use crate::epub::TocItem;
use crate::fb2::Fb2Book;
use crate::format::{read_whole, DAMAGED, TOO_LARGE};
use crate::style::cascade;
use crate::style::dom::Document;
use crate::tidy::tidy;

const NONE: u32 = u32::MAX;

/// Text of this size is taken for a broken file, as is a file this long.
const LARGEST: usize = 32 << 20;
const LARGEST_FILE: u64 = 256 << 20;
/// Limits of the Huffman dictionary and of the steps it takes to unpack a book. Phrases
/// that hold other phrases, or nothing, could otherwise keep it busy for ever.
const MOST_DICTIONARIES: usize = 4096;
const MOST_PHRASES: usize = 1 << 20;
const MOST_STEPS: u64 = 1 << 27;
/// Elements and texts of the whole book, which is laid out all at once.
const MOST_NODES: usize = 1_000_000;

fn u16_at(b: &[u8], at: usize) -> u32 {
    b.get(at..at + 2).map_or(0, |v| u32::from(u16::from_be_bytes([v[0], v[1]])))
}

fn u32_at(b: &[u8], at: usize) -> u32 {
    b.get(at..at + 4).map_or(0, |v| u32::from_be_bytes([v[0], v[1], v[2], v[3]]))
}

/// The records of a Palm database.
struct Records<'a> {
    file: &'a [u8],
    offsets: Vec<usize>,
}

impl<'a> Records<'a> {
    fn read(file: &'a [u8]) -> Result<Self> {
        let count = u16_at(file, 76) as usize;
        let mut offsets: Vec<usize> = (0..count).map(|i| u32_at(file, 78 + i * 8) as usize).collect();
        offsets.push(file.len());
        if count == 0 || offsets.windows(2).any(|w| w[0] > w[1]) {
            bail!(DAMAGED);
        }
        Ok(Records { file, offsets })
    }

    fn get(&self, index: usize) -> Option<&'a [u8]> {
        let from = *self.offsets.get(index)?;
        let to = *self.offsets.get(index + 1)?;
        self.file.get(from..to)
    }
}

/// The record that describes a book.
struct Header<'a> {
    data: &'a [u8],
    /// Index of that record; the text follows it.
    at: usize,
}

impl<'a> Header<'a> {
    fn new(records: &Records<'a>, at: usize) -> Result<Self> {
        let data = records.get(at).context(DAMAGED)?;
        if data.get(16..20) != Some(b"MOBI") {
            bail!(DAMAGED);
        }
        if u16_at(data, 12) != 0 {
            bail!("This book is protected by DRM and cannot be opened.");
        }
        Ok(Header { data, at })
    }

    fn length(&self) -> usize {
        u32_at(self.data, 20) as usize
    }

    fn version(&self) -> u32 {
        u32_at(self.data, 36)
    }

    fn is_utf8(&self) -> bool {
        u32_at(self.data, 28) == 65001
    }

    fn decode(&self, bytes: &[u8]) -> String {
        let encoding = if self.is_utf8() { UTF_8 } else { WINDOWS_1252 };
        encoding.decode_without_bom_handling(bytes).0.into_owned()
    }

    /// The first record with a picture.
    fn images(&self) -> usize {
        u32_at(self.data, 108) as usize
    }

    /// A record of the extended header.
    fn extra(&self, kind: u32) -> Option<&'a [u8]> {
        if u32_at(self.data, 128) & 0x40 == 0 {
            return None;
        }
        let start = 16 + self.length();
        if self.data.get(start..start + 4) != Some(b"EXTH") {
            return None;
        }
        let mut at = start + 12;
        for _ in 0..u32_at(self.data, start + 8).min(10_000) {
            let length = u32_at(self.data, at + 4) as usize;
            if length < 8 {
                return None;
            }
            if u32_at(self.data, at) == kind {
                return self.data.get(at + 8..at + length);
            }
            at += length;
        }
        None
    }

    fn number(&self, kind: u32) -> Option<u32> {
        self.extra(kind).filter(|v| v.len() == 4).map(|v| u32_at(v, 0)).filter(|&n| n != NONE)
    }

    fn title(&self) -> String {
        if let Some(title) = self.extra(503) {
            return self.decode(title);
        }
        let (from, length) = (u32_at(self.data, 84) as usize, u32_at(self.data, 88) as usize);
        self.data.get(from..from + length).map(|t| self.decode(t)).unwrap_or_default()
    }

    fn author(&self) -> String {
        self.extra(100).map(|a| self.decode(a)).unwrap_or_default()
    }

    /// The text of the whole book, unpacked.
    fn text(&self, records: &Records) -> Result<Vec<u8>> {
        let compression = u16_at(self.data, 0);
        let count = u16_at(self.data, 8) as usize;
        let flags = if self.length() >= 228 && self.version() >= 5 { u16_at(self.data, 242) } else { 0 };
        let mut huff = match compression {
            17480 => Some(Huff::read(records, self)?),
            1 | 2 => None,
            _ => bail!(DAMAGED),
        };
        let mut out = Vec::new();
        let mut steps = 0;
        for i in 1..=count {
            let record = records.get(self.at + i).context(DAMAGED)?;
            let record = &record[..record.len() - trailing(record, flags)];
            match &mut huff {
                Some(huff) => huff.unpack(record, &mut out, &mut steps, 0)?,
                None if compression == 2 => palmdoc(record, &mut out),
                None => out.extend_from_slice(record),
            }
            if out.len() > LARGEST {
                bail!(DAMAGED);
            }
        }
        Ok(out)
    }
}

/// How many bytes at the end of a text record are not text.
fn trailing(data: &[u8], flags: u32) -> usize {
    let mut size = data.len();
    for bit in 1..16 {
        if flags >> bit & 1 == 0 {
            continue;
        }
        // The size of an entry is written backwards at its own end.
        let (mut value, mut shift, mut at) = (0usize, 0, size);
        while at > 0 && shift < 28 {
            let byte = data[at - 1];
            value |= usize::from(byte & 0x7f) << shift;
            shift += 7;
            at -= 1;
            if byte & 0x80 != 0 {
                break;
            }
        }
        size = size.saturating_sub(value);
    }
    if flags & 1 != 0 && size > 0 {
        size = size.saturating_sub(usize::from(data[size - 1] & 3) + 1);
    }
    data.len() - size
}

fn palmdoc(data: &[u8], out: &mut Vec<u8>) {
    let mut at = 0;
    while at < data.len() {
        let c = data[at];
        at += 1;
        match c {
            1..=8 => {
                let end = (at + usize::from(c)).min(data.len());
                out.extend_from_slice(&data[at..end]);
                at = end;
            }
            0 | 9..=0x7f => out.push(c),
            0x80..=0xbf => {
                let Some(&next) = data.get(at) else { return };
                at += 1;
                let pair = usize::from(c) << 8 | usize::from(next);
                let distance = pair >> 3 & 0x7ff;
                for _ in 0..(pair & 7) + 3 {
                    if distance == 0 || distance > out.len() {
                        break;
                    }
                    out.push(out[out.len() - distance]);
                }
            }
            _ => out.extend_from_slice(&[b' ', c ^ 0x80]),
        }
    }
}

/// The other compression, with a dictionary of phrases that may be packed themselves.
struct Huff<'a> {
    first: Vec<u32>,
    min: [u64; 33],
    max: [u64; 33],
    phrases: Vec<(&'a [u8], bool)>,
}

impl<'a> Huff<'a> {
    fn read(records: &Records<'a>, header: &Header) -> Result<Self> {
        let at = header.at + u32_at(header.data, 112) as usize;
        let count = u32_at(header.data, 116) as usize;
        let huff = records.get(at).filter(|h| h.starts_with(b"HUFF")).context(DAMAGED)?;
        let (off1, off2) = (u32_at(huff, 8) as usize, u32_at(huff, 12) as usize);
        let first = (0..256).map(|i| u32_at(huff, off1 + i * 4)).collect();
        let (mut min, mut max) = ([0u64; 33], [0u64; 33]);
        for length in 1..33 {
            let at = off2 + (length - 1) * 8;
            min[length] = u64::from(u32_at(huff, at)) << (32 - length);
            max[length] = ((u64::from(u32_at(huff, at + 4)) + 1) << (32 - length)).wrapping_sub(1);
        }
        let mut phrases = Vec::new();
        for i in 1..count.min(MOST_DICTIONARIES) {
            let cdic = records.get(at + i).filter(|c| c.starts_with(b"CDIC")).context(DAMAGED)?;
            let total = u32_at(cdic, 8) as usize;
            let bits = u32_at(cdic, 12).min(16);
            for n in 0..(1usize << bits).min(total.saturating_sub(phrases.len())) {
                let offset = u16_at(cdic, 16 + n * 2) as usize;
                let length = u16_at(cdic, 16 + offset);
                let from = 18 + offset;
                let phrase = cdic.get(from..from + (length & 0x7fff) as usize).context(DAMAGED)?;
                phrases.push((phrase, length & 0x8000 != 0));
            }
            if phrases.len() > MOST_PHRASES {
                bail!(DAMAGED);
            }
        }
        Ok(Huff { first, min, max, phrases })
    }

    fn unpack(&self, data: &[u8], out: &mut Vec<u8>, steps: &mut u64, depth: u32) -> Result<()> {
        if depth > 32 {
            bail!(DAMAGED);
        }
        let word = |at: usize| {
            (0..8).fold(0u64, |v, i| v << 8 | u64::from(data.get(at + i).copied().unwrap_or(0)))
        };
        let mut left = data.len() as i64 * 8;
        let (mut at, mut x, mut n) = (0, word(0), 32i32);
        loop {
            if n <= 0 {
                at += 4;
                x = word(at);
                n += 32;
            }
            let code = x >> n & 0xffff_ffff;
            let entry = self.first[(code >> 24) as usize];
            let mut length = (entry & 0x1f) as usize;
            if length == 0 {
                bail!(DAMAGED);
            }
            let max = if entry & 0x80 != 0 {
                ((u64::from(entry >> 8) + 1) << (32 - length)).wrapping_sub(1)
            } else {
                while length < 32 && code < self.min[length] {
                    length += 1;
                }
                self.max[length]
            };
            n -= length as i32;
            left -= length as i64;
            if left < 0 {
                return Ok(());
            }
            *steps += 1;
            if *steps > MOST_STEPS || out.len() > LARGEST {
                bail!(DAMAGED);
            }
            let index = (max.wrapping_sub(code) >> (32 - length)) as usize;
            let &(phrase, is_plain) = self.phrases.get(index).context(DAMAGED)?;
            if is_plain {
                out.extend_from_slice(phrase);
            } else {
                self.unpack(phrase, out, steps, depth + 1)?;
            }
        }
    }
}

/// An open file: the header of the newest version of the book in it.
struct Mobi<'a> {
    records: Records<'a>,
    /// The first header, which has the names and the cover.
    main: Header<'a>,
    /// The header with the text. Files made for old readers too have two.
    body: Header<'a>,
}

impl<'a> Mobi<'a> {
    fn open(file: &'a [u8]) -> Result<Self> {
        let records = Records::read(file)?;
        let main = Header::new(&records, 0)?;
        let kf8 = main
            .number(121)
            .and_then(|at| Header::new(&records, at as usize).ok());
        let body = match kf8 {
            Some(header) => header,
            None => Header::new(&records, 0)?,
        };
        Ok(Mobi { records, main, body })
    }

    /// Pictures are numbered from the first record that has one.
    fn image(&self, index: usize) -> Option<&'a [u8]> {
        let first = [self.body.images(), self.main.images()]
            .into_iter()
            .find(|&i| i != 0 && i != NONE as usize)?;
        let bytes = self.records.get(first + index)?;
        crate::picture::size(bytes).map(|_| bytes)
    }

    fn cover(&self) -> Option<&'a [u8]> {
        let index = self.main.number(201).or_else(|| self.body.number(201))?;
        self.image(index as usize)
    }
}

pub struct Summary {
    pub title: String,
    pub author: String,
    pub cover: Option<Vec<u8>>,
}

/// What the gallery needs, without reading the text.
pub fn summary(path: &str) -> Result<Summary> {
    let file = read_whole(path, LARGEST_FILE)?;
    let book = Mobi::open(&file)?;
    Ok(Summary {
        title: book.main.title(),
        author: book.main.author(),
        cover: book.cover().map(<[u8]>::to_vec),
    })
}

/// Puts an anchor at every place that a link gives as a count of bytes.
fn anchor_positions(text: &[u8]) -> Vec<u8> {
    let mut wanted = BTreeSet::new();
    let mut at = 0;
    while let Some(found) = text[at..].windows(8).position(|w| w == b"filepos=") {
        at += found + 8;
        let digits: String = text[at..]
            .iter()
            .skip_while(|&&c| c == b'"' || c == b'\'')
            .take_while(|c| c.is_ascii_digit())
            .map(|&c| c as char)
            .collect();
        if let Ok(position) = digits.parse::<usize>() {
            wanted.insert(position);
        }
    }
    let mut out = Vec::with_capacity(text.len() + wanted.len() * 32);
    let mut done = 0;
    // The tag that is open at `seen`, if any. The text is looked through only once.
    let (mut seen, mut open) = (0, None);
    for position in wanted {
        if position >= text.len() {
            break;
        }
        for (i, &c) in text.iter().enumerate().take(position).skip(seen) {
            match c {
                b'<' => open = Some(i),
                b'>' => open = None,
                _ => {}
            }
        }
        seen = position;
        // Never inside a tag.
        let to = open.unwrap_or(position).max(done);
        out.extend_from_slice(&text[done..to]);
        out.extend_from_slice(format!("<a id=\"filepos{position}\"></a>").as_bytes());
        done = to;
    }
    out.extend_from_slice(&text[done..]);
    out
}

/// A number written with digits and letters up to V.
fn base32(s: &str) -> Option<usize> {
    s.chars().try_fold(0usize, |v, c| Some(v * 32 + c.to_digit(32)? as usize))
}

/// Points links and pictures at ids that the reader knows.
fn link(html: &mut String) {
    let mut out = String::with_capacity(html.len());
    let mut rest = html.as_str();
    let marks = ["recindex=", "kindle:embed:", "filepos="];
    // Where each mark comes next, counted from the start of the text. Looked for again
    // only once it is passed.
    let mut found = marks.map(|m| html.find(m));
    loop {
        let done = html.len() - rest.len();
        for (at, mark) in found.iter_mut().zip(marks) {
            if at.is_some_and(|at| at < done) {
                *at = rest.find(mark).map(|at| at + done);
            }
        }
        let next = found.iter().zip(marks).filter_map(|(at, m)| at.map(|at| (at - done, m))).min();
        let Some((at, mark)) = next else { break };
        out.push_str(&rest[..at]);
        let after = &rest[at + mark.len()..];
        let value = after.trim_start_matches(['"', '\'']);
        let is_quoted = value.len() < after.len();
        let end = value.find(|c: char| !c.is_ascii_alphanumeric()).unwrap_or(value.len());
        let (number, tail) = value.split_at(end);
        match mark {
            "recindex=" => {
                let n = number.parse::<usize>().unwrap_or(0);
                out.push_str(&format!("src=\"r{}\"", n.saturating_sub(1)));
                rest = if is_quoted { tail.get(1..).unwrap_or("") } else { tail };
            }
            "filepos=" => {
                let n = number.parse::<usize>().unwrap_or(0);
                out.push_str(&format!("href=\"#filepos{n}\""));
                rest = if is_quoted { tail.get(1..).unwrap_or("") } else { tail };
            }
            _ => {
                let n = base32(number).unwrap_or(0);
                out.push_str(&format!("r{}", n.saturating_sub(1)));
                // What follows names the kind of the file.
                let close = tail.find(['"', '\'', ')']).unwrap_or(0);
                rest = &tail[close..];
            }
        }
    }
    out.push_str(rest);
    *html = out;
}

pub fn open(path: &str) -> Result<Fb2Book> {
    let file = read_whole(path, LARGEST_FILE)?;
    let book = Mobi::open(&file)?;
    let mut text = book.body.text(&book.records)?;
    let is_kf8 = book.body.version() >= 8;
    if is_kf8 {
        // Styles and drawings follow the text.
        let table = u32_at(book.body.data, 192) as usize;
        if let Some(flows) = book.records.get(book.body.at + table).filter(|f| f.starts_with(b"FDST")) {
            let end = u32_at(flows, 16) as usize;
            if end > 0 {
                text.truncate(end);
            }
        }
    } else {
        text = anchor_positions(&text);
    }
    let mut html = book.body.decode(&text);
    link(&mut html);
    // Each file of a KF8 book begins with its XML declaration.
    let html = if is_kf8 { html.replace("<?xml", "<mbp:pagebreak/><?xml") } else { html };
    let found = tidy(&html, &["mbp:pagebreak"]);

    let size = |src: &str| {
        let index = src.strip_prefix('r')?.parse().ok()?;
        crate::picture::size(book.image(index)?)
    };
    let env = Env { size: &size, fonts: &HashSet::new() };
    let mut chapters = Vec::new();
    let mut nodes = 0;
    for piece in &found.pieces {
        let mut doc = Document::parse(piece).context(DAMAGED)?;
        nodes += doc.nodes.len();
        if nodes > MOST_NODES {
            bail!(TOO_LARGE);
        }
        cascade(&mut doc, &[], true, None);
        let chapter: Chapter = flatten(&doc, &env);
        if !chapter.blocks.is_empty() {
            chapters.push(chapter);
        }
    }
    if chapters.is_empty() {
        bail!(DAMAGED);
    }

    // The cover is often not a part of the text.
    let cover = book.main.number(201).or_else(|| book.body.number(201)).map(|n| format!("r{n}"));
    let mut used = BTreeSet::new();
    for c in &chapters {
        crate::book::each(&c.blocks, &mut |b| {
            used.extend(b.image.clone());
            used.extend(b.runs.iter().filter_map(|r| r.image.clone()));
        });
    }
    used.extend(cover.clone());
    let images = used
        .into_iter()
        .filter_map(|id| {
            let bytes = book.image(id.strip_prefix('r')?.parse().ok()?)?;
            Some((id, bytes.to_vec()))
        })
        .collect();

    // Headings make the contents. Without them, the page of links that the book has.
    let entries: Vec<(u32, String, String)> = if found.headings.len() >= 2 {
        let top = found.headings.iter().map(|h| h.0).min().unwrap_or(1);
        found.headings.into_iter().map(|(level, id, text)| (level - top, id, text)).collect()
    } else {
        found
            .links
            .into_iter()
            .filter(|(_, text)| text.chars().count() > 2)
            .map(|(id, text)| (0, id, text))
            .collect()
    };
    let toc = entries
        .into_iter()
        .filter_map(|(depth, id, title)| {
            let chapter = chapters.iter().position(|c| c.has_anchor(&id))? as u32;
            Some(TocItem { title, depth, chapter: Some(chapter), fragment: Some(id) })
        })
        .collect();
    Ok(Fb2Book::made(book.main.title(), book.main.author(), chapters, toc, cover, images))
}
