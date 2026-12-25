//! Types shared by the fixed-page formats, PDF and DjVu.

/// Pixels in BGRA for PDF and RGBA for DjVu; see `bgra`.
#[derive(Debug, Clone)]
pub struct PageImage {
    pub width: u32,
    pub height: u32,
    pub bgra: bool,
    pub pixels: Vec<u8>,
    pub render_us: u64,
}

/// A part of a page, in pixels of the page rendered at full size.
#[derive(Debug, Clone, Copy)]
pub struct Part {
    pub x: u32,
    pub y: u32,
    pub width: u32,
    pub height: u32,
}

/// A word with its box as fractions of the page, origin at the top left.
#[derive(Debug, Clone)]
pub struct Word {
    pub text: String,
    /// Left edge of each UTF-16 unit of `text`, for selecting parts of the word.
    pub edges: Vec<f32>,
    /// The word was broken with a hyphen and goes on in the next line.
    pub joins: bool,
    pub left: f32,
    pub top: f32,
    pub right: f32,
    pub bottom: f32,
}

#[derive(Debug, Clone)]
pub struct OutlineItem {
    pub title: String,
    pub depth: u32,
    pub page: Option<u32>,
}

/// Page size in points (PDF) or pixels (DjVu); only the ratio matters.
#[derive(Debug, Clone, Copy)]
pub struct PageSize {
    pub width: f32,
    pub height: f32,
}
