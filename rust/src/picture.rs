//! Pictures inside books, scaled to the exact pixels they cover on screen.

use std::io::Cursor;

use anyhow::{ensure, Result};
use image::imageops::{resize, FilterType};
use image::{DynamicImage, ImageReader, RgbaImage};

use crate::page::PageImage;

/// A page of extreme proportions, or a picture asked for at an extreme size, must not
/// take all the memory. This is far more than a page on the largest screen.
const MOST_PIXELS: u64 = 100_000_000;

pub fn check_pixels(width: u32, height: u32) -> Result<()> {
    ensure!(u64::from(width) * u64::from(height) <= MOST_PIXELS, "The page is too large to draw.");
    Ok(())
}

/// Pixel size from the header alone, without decoding.
pub fn size(bytes: &[u8]) -> Option<(u32, u32)> {
    ImageReader::new(Cursor::new(bytes)).with_guessed_format().ok()?.into_dimensions().ok()
}

pub fn decode(bytes: &[u8]) -> Result<DynamicImage> {
    Ok(ImageReader::new(Cursor::new(bytes)).with_guessed_format()?.decode()?)
}

/// Engravings scanned to pure black and white have stair-stepped edges baked in.
fn is_line_art(img: &RgbaImage) -> bool {
    let step = (img.len() / 4 / 20_000).max(1);
    let (mut extreme, mut all) = (0, 0);
    for p in img.pixels().step_by(step) {
        let [r, g, b, _] = p.0;
        let (lo, hi) = (r.min(g).min(b), r.max(g).max(b));
        extreme += u32::from(hi < 56 || lo > 200);
        all += 1;
    }
    extreme * 100 > all * 85
}

pub fn scale(bytes: &[u8], width: u32, height: u32) -> Result<PageImage> {
    let (width, height) = (width.max(1), height.max(1));
    check_pixels(width, height)?;
    let source = decode(bytes)?.into_rgba8();
    let enlarging = width as f32 >= source.width() as f32 * 0.8;
    let scaled = match (enlarging, is_line_art(&source)) {
        // A slight blur turns the steps into smooth strokes.
        (true, true) => resize(&soften(&source), width, height, FilterType::CatmullRom),
        (true, false) => resize(&source, width, height, FilterType::CatmullRom),
        (false, _) => resize(&source, width, height, FilterType::Lanczos3),
    };
    Ok(PageImage { width, height, bgra: false, pixels: scaled.into_raw(), render_us: 0 })
}

fn soften(img: &RgbaImage) -> RgbaImage {
    image::imageops::blur(img, 0.7)
}
