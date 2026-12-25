//! DjVu through djvu-rs.

use std::time::Instant;

use anyhow::{anyhow, ensure, Context, Result};
use djvu_rs::djvu_document::DjVuBookmark;
use djvu_rs::djvu_render::{RenderOptions, RenderRect, RenderRequest, Resampling};
use djvu_rs::text::{TextZone, TextZoneKind};
use djvu_rs::DjVuDocument;

use crate::format::DAMAGED;
use crate::page::{OutlineItem, PageImage, Part, PageSize, Word};

pub struct DjvuBook {
    doc: DjVuDocument,
    pub pages: Vec<PageSize>,
}

impl DjvuBook {
    pub fn open(path: &str) -> Result<Self> {
        Self::parse(&std::fs::read(path)?)
    }

    pub fn parse(data: &[u8]) -> Result<Self> {
        let doc = DjVuDocument::parse(data).map_err(|e| anyhow!("{e}")).context(DAMAGED)?;
        let pages = (0..doc.page_count())
            .map(|i| {
                doc.page(i)
                    .map(|p| PageSize { width: p.width() as f32, height: p.height() as f32 })
                    .map_err(|e| anyhow!("page {}: {e}", i + 1))
            })
            .collect::<Result<Vec<_>>>()
            .context(DAMAGED)?;
        ensure!(!pages.is_empty(), "This book has no pages.");
        Ok(DjvuBook { doc, pages })
    }

    pub fn render(&self, index: u32, width: u32) -> Result<PageImage> {
        self.draw(index, width, None)
    }

    /// Render a part of the page as it would be `width` pixels wide.
    pub fn render_part(&self, index: u32, width: u32, part: Part) -> Result<PageImage> {
        self.draw(index, width, Some(part))
    }

    fn draw(&self, index: u32, width: u32, part: Option<Part>) -> Result<PageImage> {
        let clock = Instant::now();
        let page = self.doc.page(index as usize).map_err(|e| anyhow!("{e}"))?;
        match &part {
            Some(part) => crate::picture::check_pixels(part.width, part.height)?,
            None => {
                let ratio = f64::from(page.height()) / f64::from(page.width().max(1));
                let height = (f64::from(width) * ratio) as u32;
                crate::picture::check_pixels(width, height)?;
            }
        }
        // Damaged chunks should cost a detail, not the whole page.
        // The default filter breaks the thin strokes of black-and-white scans.
        let opts = RenderOptions {
            permissive: true,
            resampling: Resampling::Lanczos3,
            ..RenderOptions::fit_to_width(page, width)
        };
        let mut request = RenderRequest::new(opts);
        if let Some(Part { x, y, width, height }) = part {
            request = request.region(RenderRect { x, y, width, height });
        }
        let pix = request.pixmap(page).map_err(|e| anyhow!("{e}"))?;
        Ok(PageImage {
            width: pix.width,
            height: pix.height,
            bgra: false,
            pixels: pix.data,
            render_us: clock.elapsed().as_micros() as u64,
        })
    }

    /// Words of the hidden text layer; empty when the scan has none.
    pub fn words(&self, index: u32) -> Result<Vec<Word>> {
        let page = self.doc.page(index as usize).map_err(|e| anyhow!("{e}"))?;
        let (w, h) = (page.width() as f32, page.height() as f32);
        let mut out = Vec::new();
        fn walk(z: &TextZone, w: f32, h: f32, out: &mut Vec<Word>) {
            if z.kind == TextZoneKind::Word {
                let r = &z.rect;
                let text = z.text.trim().to_owned();
                // The file has boxes for words only, so share the width out evenly.
                let n = text.encode_utf16().count().max(1) as f32;
                let edge = |i| (r.x as f32 + r.width as f32 * i as f32 / n) / w;
                out.push(Word {
                    edges: (0..n as usize).map(edge).collect(),
                    text,
                    joins: false,
                    left: r.x as f32 / w,
                    top: r.y as f32 / h,
                    right: (r.x + r.width) as f32 / w,
                    bottom: (r.y + r.height) as f32 / h,
                });
                return;
            }
            z.children.iter().for_each(|c| walk(c, w, h, out));
        }
        if let Some(layer) = page.text_layer().map_err(|e| anyhow!("{e}"))? {
            layer.zones.iter().for_each(|z| walk(z, w, h, &mut out));
        }
        Ok(out)
    }

    pub fn outline(&self) -> Vec<OutlineItem> {
        fn walk(items: &[DjVuBookmark], depth: u32, out: &mut Vec<OutlineItem>) {
            for b in items {
                let page = b.url.trim_start_matches('#').parse::<u32>().ok();
                out.push(OutlineItem {
                    title: b.title.clone(),
                    depth,
                    page: page.and_then(|p| p.checked_sub(1)),
                });
                walk(&b.children, depth + 1, out);
            }
        }
        let mut out = Vec::new();
        walk(self.doc.bookmarks(), 0, &mut out);
        out
    }
}
