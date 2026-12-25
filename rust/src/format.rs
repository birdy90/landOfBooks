//! Tells the book format from the file's content, not from its name.

use std::fs::File;
use std::io::{Read, Seek, SeekFrom};

use anyhow::{anyhow, bail, Context, Result};
use sha2::{Digest, Sha256};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Format {
    Pdf,
    Djvu,
    Epub,
    Fb2,
    /// And AZW3.
    Mobi,
    Cbz,
    Cbr,
    Txt,
    Rtf,
    /// Word 97–2004.
    Doc,
}

impl Format {
    pub fn name(self) -> &'static str {
        match self {
            Format::Pdf => "pdf",
            Format::Djvu => "djvu",
            Format::Epub => "epub",
            Format::Fb2 => "fb2",
            Format::Mobi => "mobi",
            Format::Cbz => "cbz",
            Format::Cbr => "cbr",
            Format::Txt => "txt",
            Format::Rtf => "rtf",
            Format::Doc => "doc",
        }
    }
}

/// What the user reads. The cause goes with it as the source of the error.
pub const DAMAGED: &str = "The file is damaged.";

pub fn detect(path: &str) -> Result<Format> {
    let mut head = vec![0; 1024];
    let n = File::open(path)?.read(&mut head)?;
    if n == 0 {
        bail!("The file is empty.");
    }
    head.truncate(n);
    let has = |needle: &[u8]| head.windows(needle.len()).any(|w| w == needle);
    if head.starts_with(b"{\\rtf") {
        return Ok(Format::Rtf);
    }
    if head.starts_with(&[0xD0, 0xCF, 0x11, 0xE0]) {
        return Ok(Format::Doc);
    }
    // Plain text has no mark of its own, so here the name decides.
    let is_named_text = path.to_ascii_lowercase().ends_with(".txt");
    if is_named_text && !head.starts_with(b"%PDF-") && !head.starts_with(b"PK\x03\x04") {
        return Ok(Format::Txt);
    }
    if has(b"%PDF-") {
        return Ok(Format::Pdf);
    }
    if head.starts_with(b"AT&TFORM") {
        return Ok(Format::Djvu);
    }
    if head.get(60..68) == Some(b"BOOKMOBI") {
        return Ok(Format::Mobi);
    }
    if head.starts_with(b"Rar!") {
        return Ok(Format::Cbr);
    }
    if head.starts_with(b"PK\x03\x04") {
        let mut zip = zip::ZipArchive::new(File::open(path)?).context(DAMAGED)?;
        if zip.by_name("META-INF/container.xml").is_ok() {
            return Ok(Format::Epub);
        }
        if fb2_entry(&zip).is_some() {
            return Ok(Format::Fb2);
        }
        let is_picture = |n: &str| {
            let n = n.to_ascii_lowercase();
            [".jpg", ".jpeg", ".png", ".gif", ".webp"].iter().any(|e| n.ends_with(e))
        };
        if zip.file_names().filter_map(|n| n.ok()).any(|n| is_picture(&n)) {
            return Ok(Format::Cbz);
        }
        bail!("There is no book in this archive.");
    }
    // UTF-16 files have a zero after each ASCII letter.
    let text: Vec<u8> = head.iter().copied().filter(|&b| b != 0).collect();
    if String::from_utf8_lossy(&text).to_ascii_lowercase().contains("<fictionbook") {
        return Ok(Format::Fb2);
    }
    bail!("This file is not a book or a document that the app can read.")
}

fn fb2_entry<R: Read + Seek>(zip: &zip::ZipArchive<R>) -> Option<String> {
    zip.file_names()
        .filter_map(|n| n.ok())
        .find(|n| n.to_ascii_lowercase().ends_with(".fb2"))
        .map(|n| n.into_owned())
}

/// The most that one file of an EPUB, or a FB2 book, may take when unpacked, and all
/// the files of an EPUB together. A small archive can otherwise fill the memory.
const LARGEST_PART: u64 = 64 << 20;
const LARGEST_FB2: u64 = 128 << 20;
const LARGEST_BOOK: u64 = 1 << 30;
const MOST_PARTS: usize = 20_000;
/// Entries of the contents inside each other. More would overflow the stack.
const MOST_DEPTH: usize = 512;

pub const TOO_LARGE: &str = "This book is larger than the app can safely open.";

/// Refuses an archive that is too large, or has a file that nests too deeply. The sizes
/// are the ones the archive declares: the zip reader stops with an error at a file that
/// turns out longer.
pub fn check_archive(path: &str) -> Result<()> {
    let mut zip = zip::ZipArchive::new(File::open(path)?).context(DAMAGED)?;
    if zip.len() > MOST_PARTS {
        bail!(TOO_LARGE);
    }
    let mut total = 0u64;
    for i in 0..zip.len() {
        let size = zip.by_index_raw(i).context(DAMAGED)?.size();
        total = total.saturating_add(size);
        if size > LARGEST_PART || total > LARGEST_BOOK {
            bail!(TOO_LARGE);
        }
    }
    // Any file may be named as the contents, so all of them are looked at.
    for i in 0..zip.len() {
        // A file that cannot be read here cannot be read by the EPUB library either.
        let Ok(mut entry) = zip.by_index(i) else { continue };
        let mut bytes = Vec::new();
        if entry.read_to_end(&mut bytes).is_ok() && nests_too_deeply(&bytes) {
            bail!(TOO_LARGE);
        }
    }
    Ok(())
}

/// Whether contents, read as the EPUB library reads them, hold entries too deeply in
/// each other. The library keeps these elements in a tree and walks it by calling itself.
fn nests_too_deeply(bytes: &[u8]) -> bool {
    const ENTRIES: [&str; 6] = ["nav", "li", "navMap", "pageList", "navPoint", "pageTarget"];
    if bytes.iter().filter(|&&b| b == b'<').count() <= MOST_DEPTH {
        return false;
    }
    let text = match encoding_rs::Encoding::for_bom(bytes) {
        Some((encoding, _)) => encoding.decode(bytes).0,
        None => String::from_utf8_lossy(bytes),
    };
    // Both stop at the first error.
    let mut reader = quick_xml::Reader::from_str(&text);
    let mut depth = 0usize;
    loop {
        match reader.read_event() {
            Ok(quick_xml::events::Event::Start(e)) => {
                if ENTRIES.contains(&e.local_name().as_ref()) {
                    depth += 1;
                    if depth > MOST_DEPTH {
                        return true;
                    }
                }
            }
            Ok(quick_xml::events::Event::End(e)) => {
                if ENTRIES.contains(&e.local_name().as_ref()) {
                    depth = depth.saturating_sub(1);
                }
            }
            Ok(quick_xml::events::Event::Eof) | Err(_) => return false,
            Ok(_) => {}
        }
    }
}

/// Contents of an FB2 book, plain or zipped.
pub fn read_fb2(path: &str) -> Result<Vec<u8>> {
    let bytes = read_whole(path, LARGEST_FB2)?;
    if !bytes.starts_with(b"PK\x03\x04") {
        return Ok(bytes);
    }
    let mut zip = zip::ZipArchive::new(std::io::Cursor::new(bytes)).context(DAMAGED)?;
    let name = fb2_entry(&zip).context("no FB2 book in the archive")?;
    let mut out = Vec::new();
    let entry = zip.by_name(&name)?;
    if entry.size() > LARGEST_FB2 {
        bail!(TOO_LARGE);
    }
    entry.take(LARGEST_FB2).read_to_end(&mut out).context(DAMAGED)?;
    Ok(out)
}

/// A whole file, unless it is longer than `most`.
pub fn read_whole(path: &str, most: u64) -> Result<Vec<u8>> {
    let mut out = Vec::new();
    File::open(path)?.take(most + 1).read_to_end(&mut out)?;
    if out.len() as u64 > most {
        bail!(TOO_LARGE);
    }
    Ok(out)
}

/// Identifies a book by content, so that it keeps its place after a move or a
/// rename. Large files are sampled: the size, both ends and the middle.
pub fn fingerprint(path: &str) -> Result<String> {
    const PART: u64 = 256 * 1024;
    let mut file = File::open(path)?;
    let size = file.metadata()?.len();
    if size == 0 {
        return Err(anyhow!("The file is empty."));
    }
    let mut hash = Sha256::new();
    hash.update(size.to_le_bytes());
    let mut take = |from: u64, len: u64| -> Result<()> {
        file.seek(SeekFrom::Start(from))?;
        let mut part = Vec::new();
        (&mut file).take(len).read_to_end(&mut part)?;
        hash.update(&part);
        Ok(())
    };
    if size <= PART * 3 {
        take(0, size)?;
    } else {
        take(0, PART)?;
        take(size / 2, PART)?;
        take(size - PART, PART)?;
    }
    Ok(hash.finalize().iter().take(16).map(|b| format!("{b:02x}")).collect())
}
