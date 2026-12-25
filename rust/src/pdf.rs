//! PDF through PDFium. PDFium is not thread safe, so one worker thread owns it.

use std::collections::HashMap;
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::path::PathBuf;
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::mpsc::{channel, Sender};
use std::sync::OnceLock;
use std::time::Instant;

use anyhow::{anyhow, ensure, Result};
use pdfium_render::prelude::*;

use crate::page::{OutlineItem, PageImage, Part, PageSize, Word};

type Job = Box<dyn FnOnce(&mut Worker) + Send>;

struct Worker {
    pdfium: &'static Pdfium,
    docs: HashMap<u32, PdfDocument<'static>>,
}

/// PDFium lies where the build puts it: in the app's Frameworks folder on macOS, in `lib`
/// next to the program on Linux, next to it on Windows. No path is taken from outside: a
/// library is code.
fn library_path() -> PathBuf {
    let exe = std::env::current_exe().unwrap_or_default();
    let (up, name) = if cfg!(target_os = "macos") {
        (2, "Frameworks/libpdfium.dylib")
    } else if cfg!(windows) {
        (1, "pdfium.dll")
    } else {
        (1, "lib/libpdfium.so")
    };
    exe.ancestors().nth(up).map(|p| p.join(name)).unwrap_or_default()
}

fn worker() -> &'static Sender<Job> {
    static TX: OnceLock<Sender<Job>> = OnceLock::new();
    TX.get_or_init(|| {
        let (tx, rx) = channel::<Job>();
        std::thread::Builder::new()
            .name("pdfium".into())
            .spawn(move || {
                let path = library_path();
                let bindings = match Pdfium::bind_to_library(&path) {
                    Ok(b) => b,
                    // Dropping `rx` makes every later call report the failure.
                    Err(e) => return eprintln!("cannot load {}: {e}", path.display()),
                };
                let pdfium = Box::leak(Box::new(Pdfium::new(bindings)));
                let mut w = Worker { pdfium, docs: HashMap::new() };
                while let Ok(job) = rx.recv() {
                    // A page that breaks the library must not take all other books with it.
                    let _ = catch_unwind(AssertUnwindSafe(|| job(&mut w)));
                }
            })
            .expect("spawn pdfium thread");
        tx
    })
}

fn run<T: Send + 'static>(f: impl FnOnce(&mut Worker) -> Result<T> + Send + 'static) -> Result<T> {
    let (tx, rx) = channel();
    worker()
        .send(Box::new(move |w| {
            let _ = tx.send(f(w));
        }))
        .map_err(|_| anyhow!("PDFium is not available"))?;
    rx.recv().map_err(|_| anyhow!("The file is damaged."))?
}

pub struct PdfBook {
    id: u32,
    pub pages: Vec<PageSize>,
}

impl Drop for PdfBook {
    fn drop(&mut self) {
        let id = self.id;
        let _ = worker().send(Box::new(move |w| {
            w.docs.remove(&id);
        }));
    }
}

fn page<'a>(w: &'a Worker, id: u32, index: u32) -> Result<PdfPage<'a>> {
    let doc = w.docs.get(&id).ok_or_else(|| anyhow!("document is closed"))?;
    Ok(doc.pages().get(index as PdfPageIndex)?)
}

/// The error for a file that needs a password, or got a wrong one.
#[derive(Debug)]
pub struct Locked;

impl std::fmt::Display for Locked {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("The file needs a password.")
    }
}

impl std::error::Error for Locked {}

impl PdfBook {
    pub fn open(path: &str) -> Result<Self> {
        Self::unlock(path, None)
    }

    /// The password is not kept.
    pub fn unlock(path: &str, password: Option<String>) -> Result<Self> {
        static NEXT: AtomicU32 = AtomicU32::new(1);
        let id = NEXT.fetch_add(1, Ordering::Relaxed);
        let path = path.to_owned();
        let pages = run(move |w| {
            let doc = w.pdfium.load_pdf_from_file(&path, password.as_deref()).map_err(|e| match e {
                PdfiumError::PdfiumLibraryInternalError(PdfiumInternalError::PasswordError) => {
                    anyhow::Error::new(Locked)
                }
                e => anyhow!("{e:?}").context("The file is damaged."),
            })?;
            let sizes: Vec<_> = doc
                .pages()
                .page_sizes()?
                .iter()
                .map(|r| PageSize { width: r.width().value, height: r.height().value })
                .collect();
            ensure!(!sizes.is_empty(), "This book has no pages.");
            w.docs.insert(id, doc);
            Ok(sizes)
        })?;
        Ok(PdfBook { id, pages })
    }

    /// Render a page to the exact pixel width; height follows the page ratio.
    pub fn render(&self, index: u32, width: u32) -> Result<PageImage> {
        if let Some(size) = self.pages.get(index as usize) {
            let height = (width as f32 * size.height / size.width.max(1.0)) as u32;
            crate::picture::check_pixels(width, height)?;
        }
        let id = self.id;
        run(move |w| {
            let clock = Instant::now();
            let config = PdfRenderConfig::new()
                .set_target_width(width as Pixels)
                .set_format(PdfBitmapFormat::BGRA)
                // The crate turns the bytes around into RGBA unless it is told not to.
                .set_reverse_byte_order(false)
                .set_clear_color(PdfColor::WHITE)
                .render_form_data(true);
            let page = page(w, id, index)?;
            let bitmap = page.render_with_config(&config)?;
            Ok(PageImage {
                width: bitmap.width() as u32,
                height: bitmap.height() as u32,
                bgra: true,
                pixels: bitmap.as_raw_bytes(),
                render_us: clock.elapsed().as_micros() as u64,
            })
        })
    }

    /// Render a part of the page as it would be `width` pixels wide. Memory depends only
    /// on the size of the part.
    pub fn render_part(&self, index: u32, width: u32, part: Part) -> Result<PageImage> {
        crate::picture::check_pixels(part.width, part.height)?;
        let id = self.id;
        run(move |w| {
            let clock = Instant::now();
            let page = page(w, id, index)?;
            let config = PdfRenderConfig::new()
                .set_target_width(width as Pixels)
                .set_format(PdfBitmapFormat::BGRA)
                // The crate turns the bytes around into RGBA unless it is told not to.
                .set_reverse_byte_order(false)
                .set_clear_color(PdfColor::WHITE)
                .render_form_data(true)
                .set_origin(-(part.x as Pixels), -(part.y as Pixels));
            let (pw, ph) = (part.width as Pixels, part.height as Pixels);
            let mut bitmap = PdfBitmap::empty(pw, ph, PdfBitmapFormat::BGRA)?;
            page.render_into_bitmap_with_config(&mut bitmap, &config)?;
            Ok(PageImage {
                width: part.width,
                height: part.height,
                bgra: true,
                pixels: bitmap.as_raw_bytes(),
                render_us: clock.elapsed().as_micros() as u64,
            })
        })
    }

    pub fn words(&self, index: u32) -> Result<Vec<Word>> {
        let id = self.id;
        run(move |w| {
            let page = page(w, id, index)?;
            let (pw, ph) = (page.width().value, page.height().value);
            let text = page.text()?;
            let mut words = Vec::new();
            let mut word: Option<Word> = None;
            for c in text.chars().iter() {
                // PDFium puts these where a hyphen only breaks a word.
                if let (Some('\u{2}' | '\u{FFFE}' | '\u{AD}'), Some(w)) =
                    (c.unicode_char(), &mut word)
                {
                    w.joins = true;
                    words.extend(word.take());
                    continue;
                }
                let ch = c.unicode_char().filter(|c| !c.is_whitespace() && !c.is_control());
                let bounds = c.loose_bounds();
                let (Some(ch), Ok(b)) = (ch, bounds) else {
                    words.extend(word.take());
                    continue;
                };
                let (l, r) = (b.left().value / pw, b.right().value / pw);
                let (t, bt) = (1.0 - b.top().value / ph, 1.0 - b.bottom().value / ph);
                match &mut word {
                    Some(w) if l >= w.left - 0.02 && t < w.bottom && bt > w.top => {
                        w.text.push(ch);
                        w.edges.extend(std::iter::repeat_n(l, ch.len_utf16()));
                        w.left = w.left.min(l);
                        w.top = w.top.min(t);
                        w.right = w.right.max(r);
                        w.bottom = w.bottom.max(bt);
                    }
                    _ => {
                        words.extend(word.take());
                        word = Some(Word {
                            text: ch.to_string(),
                            edges: vec![l; ch.len_utf16()],
                            joins: false,
                            left: l,
                            top: t,
                            right: r,
                            bottom: bt,
                        });
                    }
                }
            }
            words.extend(word);
            Ok(words)
        })
    }

    pub fn title_and_author(&self) -> Result<(String, String)> {
        use PdfDocumentMetadataTagType::{Author, Title};
        let id = self.id;
        run(move |w| {
            let doc = w.docs.get(&id).ok_or_else(|| anyhow!("document is closed"))?;
            let tag = |t| doc.metadata().get(t).map(|t| t.value().to_owned()).unwrap_or_default();
            Ok((tag(Title), tag(Author)))
        })
    }

    pub fn outline(&self) -> Result<Vec<OutlineItem>> {
        fn walk(first: Option<PdfBookmark>, depth: u32, out: &mut Vec<OutlineItem>) {
            let mut next = first;
            // Broken files can contain cycles.
            while let Some(b) = next.filter(|_| out.len() < 20_000 && depth < 32) {
                let page = match (b.destination(), b.action()) {
                    (Some(d), _) => d.page_index().ok(),
                    (None, Some(PdfAction::LocalDestination(a))) => {
                        a.destination().ok().and_then(|d| d.page_index().ok())
                    }
                    _ => None,
                };
                out.push(OutlineItem {
                    title: b.title().unwrap_or_default(),
                    depth,
                    page: page.map(|p| p as u32),
                });
                walk(b.first_child(), depth + 1, out);
                next = b.next_sibling();
            }
        }
        let id = self.id;
        run(move |w| {
            let doc = w.docs.get(&id).ok_or_else(|| anyhow!("document is closed"))?;
            let mut out = Vec::new();
            walk(doc.bookmarks().root(), 0, &mut out);
            Ok(out)
        })
    }
}
