//! What the gallery needs to know about a file: title, author and a cover.

use std::path::Path;

use anyhow::{Context, Result};
use image::{DynamicImage, RgbaImage};

use crate::format::{detect, fingerprint, Format};
use crate::page::PageImage;
use crate::{comic::ComicBook, mobi};
use crate::{djvu::DjvuBook, epub::EpubBook, fb2::Fb2Book, pdf::Locked, pdf::PdfBook, picture};

const COVER_WIDTH: u32 = 400;
const MAX_COVER_HEIGHT: u32 = 640;

pub struct Meta {
    pub fingerprint: String,
    pub format: Format,
    pub title: String,
    pub author: String,
}

pub fn read_meta(path: &str) -> Result<Meta> {
    let format = detect(path)?;
    let (title, author) = match format {
        Format::Pdf => match PdfBook::open(path) {
            Ok(b) => b.title_and_author()?,
            // The password is asked for when the book is opened.
            Err(e) if e.is::<Locked>() => Default::default(),
            Err(e) => return Err(e),
        },
        Format::Djvu => {
            DjvuBook::open(path)?;
            Default::default()
        }
        Format::Epub => {
            let b = EpubBook::open(path)?;
            (b.title(), b.author())
        }
        Format::Fb2 => {
            let b = Fb2Book::open(path)?;
            (b.title, b.author)
        }
        Format::Mobi => {
            let s = mobi::summary(path)?;
            (s.title, s.author)
        }
        // The name of the file says more than anything inside.
        Format::Txt | Format::Rtf | Format::Doc => Default::default(),
        Format::Cbz | Format::Cbr => {
            ComicBook::open(path)?;
            Default::default()
        }
    };
    let title = title.split_whitespace().collect::<Vec<_>>().join(" ");
    // An author next to a junk title is usually whoever exported the file.
    let (title, author) = if is_junk(&title) {
        (title_from_name(path), String::new())
    } else {
        (title, if is_junk(&author) { String::new() } else { author })
    };
    Ok(Meta { fingerprint: fingerprint(path)?, format, title, author })
}

/// What is known of a book without reading it: the name of its file.
pub fn unread_meta(path: &str) -> Result<Meta> {
    Ok(Meta {
        format: detect(path)?,
        fingerprint: fingerprint(path)?,
        title: title_from_name(path),
        author: String::new(),
    })
}

/// Many PDF files carry the name of the program or a temporary file as a title.
fn is_junk(s: &str) -> bool {
    let l = s.trim().to_lowercase();
    l.is_empty()
        || l.contains('\u{FFFD}')
        || ["untitled", "unknown", "microsoft word", "mergedfile", "slide 1", "document1", "без имени", "без названия"]
            .iter()
            .any(|j| l.starts_with(j))
        || [".doc", ".docx", ".indd", ".qxd", ".pdf", ".tex", ".dvi", ".rtf"]
            .iter()
            .any(|j| l.ends_with(j))
}

fn title_from_name(path: &str) -> String {
    let name = Path::new(path).file_name().unwrap_or_default().to_string_lossy().into_owned();
    let mut name = name.as_str();
    while let Some((stem, ext)) = name.rsplit_once('.') {
        if !["pdf", "epub", "fb2", "zip", "djvu", "djv", "mobi", "azw3", "azw", "cbz", "cbr", "txt", "rtf", "doc"].contains(&&*ext.to_lowercase()) {
            break;
        }
        name = stem;
    }
    name.replace('_', " ").split_whitespace().collect::<Vec<_>>().join(" ")
}

/// Writes a cover thumbnail to `out`. `false` when the book has no picture to use.
pub fn write_cover(path: &str, out: &str) -> Result<bool> {
    let Some(img) = find_cover(path)? else { return Ok(false) };
    save(&img, out)?;
    Ok(true)
}

/// Whether the book comes with a picture for its cover.
pub fn has_picture(path: &str) -> Result<bool> {
    Ok(find_cover(path)?.is_some())
}

/// The same from a picture file.
pub fn write_picture(path: &str, out: &str) -> Result<()> {
    save(&picture::decode(&std::fs::read(path)?)?, out)
}

fn save(img: &DynamicImage, out: &str) -> Result<()> {
    let small = img.resize(COVER_WIDTH, MAX_COVER_HEIGHT, image::imageops::FilterType::Lanczos3);
    // Flatten transparency onto paper.
    let mut flat = small.to_rgba8();
    for p in flat.pixels_mut() {
        let a = u32::from(p.0[3]);
        for c in &mut p.0[..3] {
            *c = ((u32::from(*c) * a + 255 * (255 - a)) / 255) as u8;
        }
    }
    let rgb = DynamicImage::ImageRgba8(flat).into_rgb8();
    // Write next to the target first: a half-written cover must never be shown.
    let part = format!("{out}.part");
    let file = std::io::BufWriter::new(std::fs::File::create(&part)?);
    image::codecs::jpeg::JpegEncoder::new_with_quality(file, 88).encode_image(&rgb)?;
    std::fs::rename(&part, out)?;
    Ok(())
}

fn find_cover(path: &str) -> Result<Option<DynamicImage>> {
    let bytes = match detect(path)? {
        Format::Pdf => return page(PdfBook::open(path)?.render(0, COVER_WIDTH * 2)?).map(Some),
        Format::Djvu => return page(DjvuBook::open(path)?.render(0, COVER_WIDTH * 2)?).map(Some),
        Format::Epub => EpubBook::open(path)?.cover(),
        Format::Fb2 => Fb2Book::open(path)?.cover(),
        Format::Mobi => mobi::summary(path)?.cover,
        Format::Cbz | Format::Cbr => ComicBook::open(path)?.cover(),
        Format::Txt | Format::Rtf | Format::Doc => None,
    };
    // A broken or vector cover is the same as none.
    Ok(bytes.and_then(|b| picture::decode(&b).ok()))
}

fn page(mut p: PageImage) -> Result<DynamicImage> {
    if p.bgra {
        p.pixels.chunks_exact_mut(4).for_each(|px| px.swap(0, 2));
    }
    let img = RgbaImage::from_raw(p.width, p.height, p.pixels).context("bad page picture")?;
    Ok(DynamicImage::ImageRgba8(img))
}
