use anyhow::{anyhow, bail, Result};
use flutter_rust_bridge::frb;

pub use crate::book::{
    Align, Block, BlockKind, BookBox, Border, BoxPart, BoxStyle, Cell, Chapter, Family, FontFile,
    Frame, Len, LineKind, Row, Run, Table, VAlign,
};
pub use crate::epub::{ChapterTimings, Target, TocItem};
pub use crate::fixed::{FixedPage, FixedPart};
pub use crate::page::{OutlineItem, PageSize, Part, Word};
use crate::format::{detect, Format};
use crate::page::PageImage;

#[frb(init)]
pub fn init_app() {}

/// Pixels that stay on this side, so that they go at once when they are not needed. In
/// Dart's memory tens of megabytes would wait for the garbage collector.
#[frb(opaque)]
pub struct Picture(PageImage);

pub struct PictureInfo {
    pub width: u32,
    pub height: u32,
    pub bgra: bool,
    pub address: i64,
    pub length: i64,
}

impl Picture {
    /// The address is good until the picture is disposed of.
    #[frb(sync)]
    pub fn info(&self) -> PictureInfo {
        let p = &self.0;
        PictureInfo {
            width: p.width,
            height: p.height,
            bgra: p.bgra,
            address: p.pixels.as_ptr() as i64,
            length: p.pixels.len() as i64,
        }
    }
}

/// Gives memory that was freed back to the system. The allocator would keep it for
/// later. Windows does this well enough by itself.
pub fn release_memory() {
    #[cfg(target_os = "macos")]
    {
        extern "C" {
            fn malloc_zone_pressure_relief(zone: *mut std::ffi::c_void, goal: usize) -> usize;
        }
        // SAFETY: a null zone means all of them, and a goal of 0 as much as possible.
        unsafe { malloc_zone_pressure_relief(std::ptr::null_mut(), 0) };
    }
    #[cfg(all(target_os = "linux", target_env = "gnu"))]
    {
        extern "C" {
            fn malloc_trim(pad: usize) -> std::ffi::c_int;
        }
        // SAFETY: only unused memory of the allocator is given back.
        unsafe { malloc_trim(0) };
    }
}

/// Why a book did not open.
pub enum OpenFailure {
    /// A PDF that needs a password, or got a wrong one.
    Locked,
    Unreadable,
}

pub struct OpenError {
    pub kind: OpenFailure,
    /// To be shown to the reader.
    pub message: String,
}

impl From<anyhow::Error> for OpenError {
    fn from(e: anyhow::Error) -> Self {
        let kind = if e.is::<crate::pdf::Locked>() {
            OpenFailure::Locked
        } else {
            OpenFailure::Unreadable
        };
        OpenError { kind, message: e.to_string() }
    }
}

/// A PDF, DjVu or comic book: pages of a fixed size.
#[frb(opaque)]
pub enum PagedBook {
    Pdf(crate::pdf::PdfBook),
    Djvu(crate::djvu::DjvuBook),
    Comic(crate::comic::ComicBook),
}

impl PagedBook {
    pub fn open(path: String, password: Option<String>) -> Result<PagedBook, OpenError> {
        let book = match detect(&path)? {
            Format::Pdf => PagedBook::Pdf(crate::pdf::PdfBook::unlock(&path, password)?),
            Format::Djvu => PagedBook::Djvu(crate::djvu::DjvuBook::open(&path)?),
            Format::Cbz | Format::Cbr => PagedBook::Comic(crate::comic::ComicBook::open(&path)?),
            f => return Err(anyhow!("{} is not a book of pages", f.name()).into()),
        };
        Ok(book)
    }

    #[frb(sync)]
    pub fn pages(&self) -> Vec<PageSize> {
        match self {
            PagedBook::Pdf(b) => b.pages.clone(),
            PagedBook::Djvu(b) => b.pages.clone(),
            PagedBook::Comic(b) => b.pages.clone(),
        }
    }

    /// `width` is in physical pixels.
    pub fn render(&self, page: u32, width: u32) -> Result<Picture> {
        match self {
            PagedBook::Pdf(b) => b.render(page, width).map(Picture),
            PagedBook::Djvu(b) => b.render(page, width).map(Picture),
            PagedBook::Comic(b) => b.render(page, width).map(Picture),
        }
    }

    /// A part of the page rendered `width` pixels wide, for zoom.
    pub fn render_part(&self, page: u32, width: u32, area: Part) -> Result<Picture> {
        match self {
            PagedBook::Pdf(b) => b.render_part(page, width, area).map(Picture),
            PagedBook::Djvu(b) => b.render_part(page, width, area).map(Picture),
            PagedBook::Comic(b) => b.render_part(page, width, area).map(Picture),
        }
    }

    pub fn words(&self, page: u32) -> Result<Vec<Word>> {
        match self {
            PagedBook::Pdf(b) => b.words(page),
            PagedBook::Djvu(b) => b.words(page),
            PagedBook::Comic(_) => Ok(vec![]),
        }
    }

    /// Whether any page has text to reflow; a scan is looked through to its end.
    pub fn has_text(&self) -> bool {
        (0..self.pages().len() as u32).any(|p| !self.words(p).unwrap_or_default().is_empty())
    }

    pub fn outline(&self) -> Result<Vec<OutlineItem>> {
        match self {
            PagedBook::Pdf(b) => b.outline(),
            PagedBook::Djvu(b) => Ok(b.outline()),
            PagedBook::Comic(_) => Ok(vec![]),
        }
    }
}

/// An EPUB, FB2 or MOBI book: text that the reader lays out. MOBI is read into the same
/// form as FB2.
#[frb(opaque)]
pub enum FlowBook {
    Epub(crate::epub::EpubBook),
    Fb2(crate::fb2::Fb2Book),
}

pub struct FlowInfo {
    pub title: String,
    pub author: String,
    pub chapters: u32,
    pub toc: Vec<TocItem>,
}

impl FlowBook {
    pub fn open(path: String) -> Result<FlowBook> {
        match detect(&path)? {
            Format::Epub => Ok(FlowBook::Epub(crate::epub::EpubBook::open(&path)?)),
            Format::Fb2 => Ok(FlowBook::Fb2(crate::fb2::Fb2Book::open(&path)?)),
            Format::Mobi => Ok(FlowBook::Fb2(crate::mobi::open(&path)?)),
            f @ (Format::Txt | Format::Rtf | Format::Doc) => {
                Ok(FlowBook::Fb2(crate::plain::open(&path, f)?))
            }
            f => bail!("{} is not a book of text", f.name()),
        }
    }

    /// The text of a PDF or DjVu book, set anew. Each page is an anchor `page-N`.
    pub fn reflow(path: String, password: Option<String>) -> Result<FlowBook, OpenError> {
        let book = PagedBook::open(path, password)?;
        let outline = book.outline().unwrap_or_default();
        let reflowed = crate::reflow::reflow(book.pages().len(), |p| book.words(p), outline)?;
        Ok(FlowBook::Fb2(reflowed))
    }

    pub fn info(&self) -> FlowInfo {
        match self {
            FlowBook::Epub(b) => FlowInfo {
                title: b.title(),
                author: b.author(),
                chapters: b.spine.len() as u32,
                toc: b.toc(),
            },
            FlowBook::Fb2(b) => FlowInfo {
                title: b.title.clone(),
                author: b.author.clone(),
                chapters: b.chapters.len() as u32,
                toc: b.toc.clone(),
            },
        }
    }

    /// Sizes of the pages when each file of the book is one; empty for text that flows.
    pub fn fixed_pages(&self) -> Vec<PageSize> {
        match self {
            FlowBook::Epub(b) if b.is_fixed() => {
                b.page_sizes().into_iter().map(|(width, height)| PageSize { width, height }).collect()
            }
            _ => vec![],
        }
    }

    pub fn fixed_page(&self, index: u32) -> Result<FixedPage> {
        match self {
            FlowBook::Epub(b) => b.fixed_page(index as usize),
            FlowBook::Fb2(_) => bail!("FB2 has no pages"),
        }
    }

    /// Relative length of each chapter, to show progress through the whole book.
    pub fn weights(&self) -> Vec<u32> {
        match self {
            FlowBook::Epub(b) => b.weights(),
            FlowBook::Fb2(b) => b.chapters.iter().map(|c| c.text().len() as u32 + 1).collect(),
        }
    }

    pub fn chapter(&self, index: u32, book_styles: bool, hyphens: bool) -> Result<Chapter> {
        let mut chapter = match self {
            // One damaged chapter must not close the others.
            FlowBook::Epub(b) => b
                .chapter(index as usize, book_styles, None)
                .map_or_else(|_| crate::epub::apology(), |c| c.0),
            FlowBook::Fb2(b) => {
                b.chapters.get(index as usize).ok_or_else(|| anyhow!("no such chapter"))?.clone()
            }
        };
        if hyphens {
            hyphenate_blocks(&mut chapter);
        }
        Ok(chapter)
    }

    /// Where a link in a chapter leads.
    #[frb(sync)]
    pub fn target(&self, chapter: u32, href: String) -> Target {
        match self {
            FlowBook::Epub(b) => b.target(chapter as usize, &href),
            FlowBook::Fb2(b) => b.target(&href),
        }
    }

    /// The footnote behind a link, or `None` when it leads to something else.
    pub fn note(
        &self,
        chapter: u32,
        href: String,
        book_styles: bool,
        hyphens: bool,
    ) -> Result<Option<Chapter>> {
        let mut note = match self {
            FlowBook::Epub(b) => b.note(chapter as usize, &href, book_styles)?,
            FlowBook::Fb2(b) => b.note(&href).cloned(),
        };
        if let (Some(note), true) = (&mut note, hyphens) {
            hyphenate_blocks(note);
        }
        Ok(note)
    }

    /// A font from [`Chapter::fonts`], ready to use.
    pub fn font(&self, path: String) -> Result<Vec<u8>> {
        match self {
            FlowBook::Epub(b) => b.font(&path),
            FlowBook::Fb2(_) => bail!("FB2 has no fonts"),
        }
    }

    fn image_bytes(&self, chapter: u32, src: &str) -> Result<Vec<u8>> {
        match self {
            FlowBook::Epub(b) => b.image(chapter as usize, src),
            FlowBook::Fb2(b) => {
                b.image(src).map(<[u8]>::to_vec).ok_or_else(|| anyhow!("no image {src}"))
            }
        }
    }

    /// A picture scaled to the physical pixels it covers.
    pub fn picture(&self, chapter: u32, src: String, width: u32, height: u32) -> Result<Picture> {
        crate::picture::scale(&self.image_bytes(chapter, &src)?, width, height).map(Picture)
    }
}

/// Headings and centered lines look better whole.
fn hyphenate_blocks(chapter: &mut Chapter) {
    crate::book::each_mut(&mut chapter.blocks, &mut |b| {
        if !b.keep_with_next && matches!(b.align, Align::Left | Align::Justify) {
            for run in b.runs.iter_mut().filter(|r| r.family != Family::Mono) {
                run.text = crate::hyphen::hyphenate(&run.text);
            }
        }
    });
}

/// A hit of a search, in UTF-16 units of the text.
pub struct WordRange {
    pub from: u32,
    pub to: u32,
}

/// Where `wanted`, or another form of its words, is in `text`.
#[frb(sync)]
pub fn find_words(text: String, wanted: String) -> Vec<WordRange> {
    let found = crate::words::find(&text, &wanted);
    found.into_iter().map(|(from, to)| WordRange { from, to }).collect()
}

#[frb(sync)]
pub fn hyphenate(text: String) -> String {
    crate::hyphen::hyphenate(&text)
}

/// Whether the book comes with a picture for its cover.
pub fn has_cover(path: String) -> Result<bool> {
    crate::cover::has_picture(&path)
}
