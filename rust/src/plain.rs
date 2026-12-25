//! Plain text, RTF and old Word documents. Their paragraphs are written out as a
//! FictionBook, so that they are read like any other book.

use std::fs::File;
use std::io::Read;

use anyhow::{bail, Context, Result};
use encoding_rs::{Encoding, KOI8_R, UTF_8, WINDOWS_1251, WINDOWS_1252};

use crate::fb2::Fb2Book;
use crate::format::{Format, DAMAGED};

/// Larger files would take too much memory to lay out.
const LARGEST_FILE: u64 = 48 << 20;
const MOST_TEXT: usize = 12 << 20;
/// The book is cut into parts of about this many bytes, so that only one is laid out.
const PART: usize = 60 << 10;
const LONGEST_PARAGRAPH: usize = 8 << 10;
const MOST_PARAGRAPHS: usize = 400_000;

const TOO_LARGE: &str = "This file is too large to open.";

#[derive(Default)]
struct Span {
    text: String,
    bold: bool,
    italic: bool,
}

type Paragraph = Vec<Span>;

pub fn open(path: &str, format: Format) -> Result<Fb2Book> {
    if std::fs::metadata(path)?.len() > LARGEST_FILE {
        bail!(TOO_LARGE);
    }
    let paragraphs = match format {
        Format::Txt => text(&read(path)?),
        Format::Rtf => rtf(&read(path)?)?,
        Format::Doc => doc(path)?,
        _ => bail!(DAMAGED),
    };
    let mut book = Fb2Book::parse(fictionbook(paragraphs)?.as_bytes())?;
    // Short paragraphs at the start of a part are not headings here.
    book.toc.clear();
    Ok(book)
}

fn read(path: &str) -> Result<Vec<u8>> {
    let mut out = Vec::new();
    File::open(path)?.take(LARGEST_FILE).read_to_end(&mut out)?;
    Ok(out)
}

fn push_escaped(out: &mut String, text: &str) {
    for c in text.chars() {
        match c {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            '\t' => out.push(' '),
            c if c.is_control() || matches!(c, '\u{FFFE}' | '\u{FFFF}') => {}
            c => out.push(c),
        }
    }
}

fn fictionbook(paragraphs: Vec<Paragraph>) -> Result<String> {
    if paragraphs.len() > MOST_PARAGRAPHS {
        bail!(TOO_LARGE);
    }
    let mut out = String::from("<FictionBook><body><section>");
    let (mut part, mut total) = (0, 0);
    for p in paragraphs {
        if p.iter().all(|s| s.text.trim().is_empty()) {
            continue;
        }
        if part > PART {
            out.push_str("</section><section>");
            part = 0;
        }
        out.push_str("<p>");
        let mut length = 0;
        for span in p {
            let mut rest = span.text.as_str();
            while !rest.is_empty() {
                // A file without line breaks must not become one huge paragraph.
                if length > LONGEST_PARAGRAPH {
                    out.push_str("</p><p>");
                    length = 0;
                }
                let mut end = rest.len().min(LONGEST_PARAGRAPH);
                while !rest.is_char_boundary(end) {
                    end -= 1;
                }
                if end < rest.len() {
                    end = rest[..end].rfind(' ').map_or(end, |i| i + 1);
                }
                let (now, later) = rest.split_at(end);
                if span.bold {
                    out.push_str("<strong>");
                }
                if span.italic {
                    out.push_str("<emphasis>");
                }
                push_escaped(&mut out, now);
                if span.italic {
                    out.push_str("</emphasis>");
                }
                if span.bold {
                    out.push_str("</strong>");
                }
                length += now.len();
                part += now.len();
                total += now.len();
                rest = later;
            }
        }
        out.push_str("</p>");
        if total > MOST_TEXT {
            bail!(TOO_LARGE);
        }
    }
    if total == 0 {
        bail!("There is no text in this file.");
    }
    out.push_str("</section></body></FictionBook>");
    Ok(out)
}

fn plain(text: String) -> Paragraph {
    vec![Span { text, ..Span::default() }]
}

// Plain text

/// UTF-8 or UTF-16, and otherwise the old Russian or Western code pages.
fn decode(bytes: &[u8]) -> String {
    if let Some((encoding, _)) = Encoding::for_bom(bytes) {
        return encoding.decode(bytes).0.into_owned();
    }
    if let Ok(text) = std::str::from_utf8(bytes) {
        return text.to_owned();
    }
    let sample = &bytes[..bytes.len().min(64 << 10)];
    let count = |f: fn(u8) -> bool| sample.iter().filter(|&&b| f(b)).count();
    let letters = count(|b| b.is_ascii_alphabetic());
    let (low, high) = (count(|b| (0xC0..0xE0).contains(&b)), count(|b| b >= 0xE0));
    let encoding = if low + high < letters / 4 {
        // Mostly Latin letters with a few accents. Cut UTF-8 also lands here.
        if std::str::from_utf8(sample).map_or_else(|e| e.error_len().is_none(), |_| true) {
            UTF_8
        } else {
            WINDOWS_1252
        }
    } else if low > high * 2 {
        KOI8_R
    } else {
        WINDOWS_1251
    };
    encoding.decode(bytes).0.into_owned()
}

/// A line is a paragraph, unless the file is wrapped at a fixed width: then paragraphs
/// are kept apart by empty or indented lines.
fn text(bytes: &[u8]) -> Vec<Paragraph> {
    let text = decode(bytes).replace("\r\n", "\n").replace('\r', "\n");
    let filled: Vec<usize> =
        text.lines().filter(|l| !l.trim().is_empty()).map(|l| l.chars().count()).collect();
    let short = filled.iter().filter(|&&n| n <= 90).count();
    let is_wrapped = short * 20 >= filled.len() * 19 && text.lines().any(|l| l.trim().is_empty());
    if !is_wrapped {
        // Empty lines are left out here: a file of nothing else would take much memory.
        let lines = text.lines().map(str::trim).filter(|l| !l.is_empty());
        return lines.take(MOST_PARAGRAPHS + 1).map(|l| plain(l.to_owned())).collect();
    }
    let mut out = Vec::new();
    let mut now = String::new();
    for line in text.lines() {
        if out.len() > MOST_PARAGRAPHS {
            break;
        }
        let indented = line.starts_with([' ', '\t']);
        if (line.trim().is_empty() || indented) && !now.is_empty() {
            out.push(plain(std::mem::take(&mut now)));
        }
        if !line.trim().is_empty() {
            if !now.is_empty() {
                now.push(' ');
            }
            now.push_str(line.trim());
        }
    }
    out.push(plain(now));
    out
}

// RTF

#[derive(Clone, Copy)]
struct State {
    skip: bool,
    fonts: bool,
    bold: bool,
    italic: bool,
    /// How many characters stand in for one given by its Unicode number.
    stand_in: u32,
    encoding: &'static Encoding,
}

fn charset(number: i32) -> Option<&'static Encoding> {
    let label = match number {
        128 => "shift_jis",
        129 => "euc-kr",
        134 => "gbk",
        136 => "big5",
        161 => "windows-1253",
        162 => "windows-1254",
        177 => "windows-1255",
        178 => "windows-1256",
        186 => "windows-1257",
        204 => "windows-1251",
        238 => "windows-1250",
        _ => return None,
    };
    Encoding::for_label(label.as_bytes())
}

#[derive(Default)]
struct Writer {
    done: Vec<Paragraph>,
    now: Paragraph,
    /// Characters in the code page of the current font, not yet decoded.
    bytes: Vec<u8>,
    units: Vec<u16>,
    length: usize,
}

impl Writer {
    fn add(&mut self, text: &str, state: &State) -> Result<()> {
        self.length += text.len();
        if self.length > MOST_TEXT {
            bail!(TOO_LARGE);
        }
        match self.now.last_mut() {
            Some(s) if s.bold == state.bold && s.italic == state.italic => s.text.push_str(text),
            _ => self.now.push(Span { text: text.to_owned(), bold: state.bold, italic: state.italic }),
        }
        Ok(())
    }

    fn flush(&mut self, state: &State) -> Result<()> {
        if !self.bytes.is_empty() {
            let bytes = std::mem::take(&mut self.bytes);
            self.add(&state.encoding.decode_without_bom_handling(&bytes).0, state)?;
        }
        if !self.units.is_empty() {
            let units = std::mem::take(&mut self.units);
            self.add(&String::from_utf16_lossy(&units), state)?;
        }
        Ok(())
    }

    fn end(&mut self) -> Result<()> {
        self.done.push(std::mem::take(&mut self.now));
        if self.done.len() > MOST_PARAGRAPHS {
            bail!(TOO_LARGE);
        }
        Ok(())
    }
}

fn rtf(bytes: &[u8]) -> Result<Vec<Paragraph>> {
    let mut state = State {
        skip: false,
        fonts: false,
        bold: false,
        italic: false,
        stand_in: 1,
        encoding: WINDOWS_1252,
    };
    let mut stack = Vec::new();
    let mut out = Writer::default();
    let mut fonts = std::collections::HashMap::new();
    let mut font = 0;
    let mut document = WINDOWS_1252;
    // Characters still to leave out after a Unicode one.
    let mut left_out = 0;
    let mut i = 0;
    while i < bytes.len() {
        let b = bytes[i];
        i += 1;
        match b {
            b'{' => {
                out.flush(&state)?;
                stack.push(state);
                if stack.len() > 1000 {
                    bail!(DAMAGED);
                }
                left_out = 0;
            }
            b'}' => {
                out.flush(&state)?;
                state = stack.pop().context(DAMAGED)?;
                left_out = 0;
            }
            b'\r' | b'\n' => {}
            b'\\' => {
                let Some(&next) = bytes.get(i) else { break };
                if !next.is_ascii_alphabetic() {
                    i += 1;
                    match next {
                        b'\'' => {
                            let code = bytes
                                .get(i..i + 2)
                                .and_then(|h| std::str::from_utf8(h).ok())
                                .and_then(|h| u8::from_str_radix(h, 16).ok());
                            i += 2;
                            if left_out > 0 {
                                left_out -= 1;
                            } else if let (Some(code), false) = (code, state.skip) {
                                if !out.units.is_empty() {
                                    out.flush(&state)?;
                                }
                                out.bytes.push(code);
                            }
                        }
                        b'*' => state.skip = true,
                        b'\\' | b'{' | b'}' if !state.skip => {
                            out.flush(&state)?;
                            out.add(&(next as char).to_string(), &state)?;
                        }
                        b'~' if !state.skip => {
                            out.flush(&state)?;
                            out.add("\u{A0}", &state)?;
                        }
                        b'_' if !state.skip => {
                            out.flush(&state)?;
                            out.add("-", &state)?;
                        }
                        b'\r' | b'\n' if !state.skip => {
                            out.flush(&state)?;
                            out.end()?;
                        }
                        _ => {}
                    }
                    continue;
                }
                let from = i;
                while bytes.get(i).is_some_and(u8::is_ascii_alphabetic) {
                    i += 1;
                }
                let word = &bytes[from..i];
                let digits = i;
                if bytes.get(i) == Some(&b'-') {
                    i += 1;
                }
                while bytes.get(i).is_some_and(u8::is_ascii_digit) {
                    i += 1;
                }
                let number: Option<i32> =
                    std::str::from_utf8(&bytes[digits..i]).ok().and_then(|d| d.parse().ok());
                if bytes.get(i) == Some(&b' ') {
                    i += 1;
                }
                if word != b"u" {
                    out.flush(&state)?;
                }
                match word {
                    b"fonttbl" => (state.skip, state.fonts) = (true, true),
                    b"colortbl" | b"stylesheet" | b"info" | b"pict" | b"object" | b"header"
                    | b"headerl" | b"headerr" | b"headerf" | b"footer" | b"footerl" | b"footerr"
                    | b"footerf" | b"footnote" | b"listtable" | b"listoverridetable" | b"revtbl" => {
                        state.skip = true
                    }
                    b"bin" => i = i.saturating_add(number.unwrap_or(0).max(0) as usize),
                    b"ansicpg" => {
                        let label = format!("windows-{}", number.unwrap_or(1252));
                        document = Encoding::for_label(label.as_bytes()).unwrap_or(WINDOWS_1252);
                        state.encoding = document;
                    }
                    b"f" if state.fonts => font = number.unwrap_or(0),
                    b"f" => {
                        let own = fonts.get(&number.unwrap_or(0)).copied();
                        state.encoding = own.unwrap_or(document);
                    }
                    b"fcharset" if state.fonts => {
                        if let Some(e) = number.and_then(charset) {
                            fonts.insert(font, e);
                        }
                    }
                    b"uc" => state.stand_in = number.unwrap_or(1).clamp(0, 16) as u32,
                    b"u" if !state.skip => {
                        if !out.bytes.is_empty() {
                            out.flush(&state)?;
                        }
                        // Given as a signed 16-bit number.
                        out.units.push(number.unwrap_or(0) as u16);
                        left_out = state.stand_in;
                    }
                    _ if state.skip => {}
                    b"par" | b"line" | b"sect" | b"page" | b"cell" | b"row" => out.end()?,
                    b"pard" => {}
                    b"plain" => (state.bold, state.italic) = (false, false),
                    b"b" => state.bold = number != Some(0),
                    b"i" => state.italic = number != Some(0),
                    b"tab" => out.add(" ", &state)?,
                    b"emdash" => out.add("—", &state)?,
                    b"endash" => out.add("–", &state)?,
                    b"lquote" => out.add("‘", &state)?,
                    b"rquote" => out.add("’", &state)?,
                    b"ldblquote" => out.add("“", &state)?,
                    b"rdblquote" => out.add("”", &state)?,
                    b"bullet" => out.add("•", &state)?,
                    _ => {}
                }
            }
            _ if left_out > 0 => left_out -= 1,
            _ if state.skip => {}
            _ => {
                if !out.units.is_empty() {
                    out.flush(&state)?;
                }
                out.bytes.push(b);
            }
        }
    }
    out.flush(&state)?;
    out.end()?;
    Ok(out.done)
}

// Word 97–2004

fn u16_at(data: &[u8], at: usize) -> Result<u16> {
    let b = data.get(at..at.saturating_add(2)).context(DAMAGED)?;
    Ok(u16::from_le_bytes([b[0], b[1]]))
}

fn u32_at(data: &[u8], at: usize) -> Result<u32> {
    Ok(u16_at(data, at)? as u32 | (u16_at(data, at.saturating_add(2))? as u32) << 16)
}

fn stream(file: &mut cfb::CompoundFile<File>, name: &str) -> Result<Vec<u8>> {
    let mut out = Vec::new();
    let stream = file.open_stream(name).context("This is not a Word document.")?;
    stream.take(LARGEST_FILE).read_to_end(&mut out).context(DAMAGED)?;
    Ok(out)
}

/// Only the words: the styles and pictures of this format are not read.
fn doc(path: &str) -> Result<Vec<Paragraph>> {
    let mut file = cfb::open(path).context(DAMAGED)?;
    let main = stream(&mut file, "WordDocument")?;
    if u16_at(&main, 2)? < 101 {
        bail!("This document is from a version of Word older than 97.");
    }
    let flags = u16_at(&main, 0x0A)?;
    if flags & 0x0100 != 0 {
        bail!("This document is protected by a password.");
    }
    let table = stream(&mut file, if flags & 0x0200 != 0 { "1Table" } else { "0Table" })?;
    // How many characters are the text itself; notes and headers come after it.
    let mut wanted = (u32_at(&main, 0x4C)? as usize).min(MOST_TEXT);
    let (from, length) = (u32_at(&main, 0x01A2)? as usize, u32_at(&main, 0x01A6)? as usize);
    let clx = table.get(from..from.saturating_add(length)).context(DAMAGED)?;

    // Some property changes, and then the table of where the pieces of text are.
    let mut at = 0;
    while clx.get(at) == Some(&1) {
        at += 3 + u16_at(clx, at + 1)? as usize;
    }
    if clx.get(at) != Some(&2) {
        bail!(DAMAGED);
    }
    let size = u32_at(clx, at + 1)? as usize;
    let pieces = clx.get(at + 5..at.saturating_add(5).saturating_add(size)).context(DAMAGED)?;
    let count = pieces.len().saturating_sub(4) / 12;

    let mut units = Vec::new();
    for i in 0..count {
        let length = u32_at(pieces, (i + 1) * 4)?.saturating_sub(u32_at(pieces, i * 4)?);
        let length = (length as usize).min(wanted);
        let place = u32_at(pieces, (count + 1) * 4 + i * 8 + 2)?;
        let offset = (place & 0x3FFF_FFFF) as usize;
        if place & 0x4000_0000 != 0 {
            let bytes = main.get(offset / 2..offset / 2 + length).context(DAMAGED)?;
            units.extend(WINDOWS_1252.decode_without_bom_handling(bytes).0.encode_utf16());
        } else {
            let bytes = main.get(offset..offset + length * 2).context(DAMAGED)?;
            units.extend(bytes.chunks_exact(2).map(|b| u16::from_le_bytes([b[0], b[1]])));
        }
        wanted -= length;
    }

    let mut out = Vec::new();
    let mut now = String::new();
    // For each open field, whether its instruction is still being read.
    let mut fields: Vec<bool> = Vec::new();
    for c in char::decode_utf16(units).map(|c| c.unwrap_or('\u{FFFD}')) {
        match c {
            '\u{13}' => fields.push(true),
            '\u{14}' => {
                if let Some(f) = fields.last_mut() {
                    *f = false;
                }
            }
            '\u{15}' => {
                fields.pop();
            }
            _ if fields.contains(&true) => {}
            // Paragraph, table cell, line and page breaks.
            '\r' | '\u{7}' | '\u{B}' | '\u{C}' => out.push(plain(std::mem::take(&mut now))),
            '\u{1E}' => now.push('-'),
            '\u{1F}' => now.push('\u{AD}'),
            '\t' => now.push(' '),
            c if c.is_control() => {}
            c => now.push(c),
        }
    }
    out.push(plain(now));
    Ok(out)
}
