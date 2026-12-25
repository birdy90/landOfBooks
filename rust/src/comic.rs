//! CBZ and CBR: an archive of pictures, one for each page. Both are read with
//! libarchive (see `build.rs`), with only the ZIP and RAR readers turned on.

use std::ffi::{c_char, c_int, c_void, CStr};
#[cfg(unix)]
use std::ffi::CString;
use std::sync::Mutex;
#[cfg(unix)]
use std::sync::OnceLock;
use std::time::Instant;

use anyhow::{bail, Context, Result};
use image::imageops::{crop_imm, resize, FilterType};
use image::RgbaImage;

use crate::page::{PageImage, PageSize, Part};
use crate::picture;

extern "C" {
    fn archive_read_new() -> *mut c_void;
    fn archive_read_free(a: *mut c_void) -> c_int;
    fn archive_read_support_format_zip(a: *mut c_void) -> c_int;
    fn archive_read_support_format_rar(a: *mut c_void) -> c_int;
    fn archive_read_support_format_rar5(a: *mut c_void) -> c_int;
    #[cfg(unix)]
    fn archive_read_open_filename(a: *mut c_void, name: *const c_char, block: usize) -> c_int;
    #[cfg(windows)]
    fn archive_read_open_filename_w(a: *mut c_void, name: *const u16, block: usize) -> c_int;
    fn archive_read_next_header(a: *mut c_void, entry: *mut *mut c_void) -> c_int;
    fn archive_entry_pathname(entry: *mut c_void) -> *const c_char;
    fn archive_entry_pathname_utf8(entry: *mut c_void) -> *const c_char;
    fn archive_read_data(a: *mut c_void, buffer: *mut c_void, size: usize) -> isize;
}

/// The end of the archive is 1; a warning is -20 and leaves the entry usable.
const WARN: c_int = -20;

/// A page larger than this is not a picture of a page.
const LARGEST: usize = 64 << 20;
/// Pages of one book, and their size together when unpacked.
const MOST_PAGES: usize = 20_000;
const LARGEST_BOOK: u64 = 4 << 30;

/// libarchive turns the names in an archive into the characters of the locale, which in
/// a process that never set one is ASCII: a page with another name would be lost. This
/// gives the current thread UTF-8 until it is dropped.
#[cfg(unix)]
struct Utf8Names(*mut c_void);

#[cfg(unix)]
extern "C" {
    fn newlocale(mask: c_int, locale: *const c_char, base: *mut c_void) -> *mut c_void;
    fn uselocale(locale: *mut c_void) -> *mut c_void;
}

/// `LC_CTYPE_MASK` and a locale with UTF-8 that is always there.
#[cfg(target_os = "macos")]
const UTF8: (c_int, &CStr) = (1 << 1, c"en_US.UTF-8");
#[cfg(all(unix, not(target_os = "macos")))]
const UTF8: (c_int, &CStr) = (1 << 0, c"C.UTF-8");

#[cfg(unix)]
impl Utf8Names {
    fn new() -> Self {
        static MADE: OnceLock<usize> = OnceLock::new();
        // SAFETY: the locale is made once and never freed; zero means it was not made,
        // and `uselocale` then only tells the one in use.
        unsafe {
            let utf8 = *MADE.get_or_init(|| newlocale(UTF8.0, UTF8.1.as_ptr(), std::ptr::null_mut()) as usize);
            Utf8Names(uselocale(utf8 as *mut c_void))
        }
    }
}

#[cfg(unix)]
impl Drop for Utf8Names {
    fn drop(&mut self) {
        // SAFETY: this was the locale of the thread.
        unsafe { uselocale(self.0) };
    }
}

/// On Windows the thread keeps UTF-8 once it has read an archive.
#[cfg(windows)]
struct Utf8Names;

#[cfg(windows)]
impl Utf8Names {
    fn new() -> Self {
        extern "C" {
            fn _configthreadlocale(flag: c_int) -> c_int;
            fn setlocale(category: c_int, locale: *const c_char) -> *const c_char;
        }
        // SAFETY: only the locale of this thread changes.
        unsafe {
            // _ENABLE_PER_THREAD_LOCALE and LC_CTYPE.
            _configthreadlocale(1);
            setlocale(2, c".UTF-8".as_ptr());
        }
        Utf8Names
    }
}

struct Archive(*mut c_void);

/// Opens the file for libarchive. Paths on Windows are UTF-16.
///
/// # Safety
/// `a` must come from `archive_read_new`.
unsafe fn open_file(a: *mut c_void, path: &str) -> Result<c_int> {
    #[cfg(unix)]
    let status = archive_read_open_filename(a, CString::new(path)?.as_ptr(), 64 * 1024);
    #[cfg(windows)]
    let status = {
        let name: Vec<u16> = path.encode_utf16().chain([0]).collect();
        archive_read_open_filename_w(a, name.as_ptr(), 64 * 1024)
    };
    Ok(status)
}

impl Archive {
    fn open(path: &str) -> Result<Self> {
        // SAFETY: the pointer is checked, and freed once, by `drop`.
        unsafe {
            let a = archive_read_new();
            if a.is_null() {
                bail!("out of memory");
            }
            let this = Archive(a);
            // Comic books are these two. Every other reader is code a file could reach.
            archive_read_support_format_zip(a);
            archive_read_support_format_rar(a);
            archive_read_support_format_rar5(a);
            if open_file(a, path)? < WARN {
                bail!(crate::format::DAMAGED);
            }
            Ok(this)
        }
    }

    /// The name of the next entry.
    fn next(&mut self) -> Option<String> {
        let mut entry = std::ptr::null_mut();
        let _names = Utf8Names::new();
        // SAFETY: the name belongs to the entry and is copied at once.
        unsafe {
            let status = archive_read_next_header(self.0, &mut entry);
            if status != 0 && status != WARN {
                return None;
            }
            let mut name = archive_entry_pathname_utf8(entry);
            if name.is_null() {
                // Bytes in no known encoding, as they are.
                name = archive_entry_pathname(entry);
            }
            Some(if name.is_null() {
                String::new()
            } else {
                CStr::from_ptr(name).to_string_lossy().into_owned()
            })
        }
    }

    /// Contents of the entry that was just named.
    fn read(&mut self) -> Result<Vec<u8>> {
        let mut out = Vec::new();
        let mut part = vec![0u8; 256 * 1024];
        loop {
            // SAFETY: at most the length of `part` is written.
            let n = unsafe { archive_read_data(self.0, part.as_mut_ptr().cast(), part.len()) };
            if n == 0 {
                return Ok(out);
            }
            if n < 0 || out.len() > LARGEST {
                bail!(crate::format::DAMAGED);
            }
            out.extend_from_slice(&part[..n as usize]);
        }
    }
}

impl Drop for Archive {
    fn drop(&mut self) {
        // SAFETY: opened by `archive_read_new`.
        unsafe { archive_read_free(self.0) };
    }
}

fn is_page(name: &str) -> bool {
    let lower = name.to_ascii_lowercase();
    let hidden = lower.split('/').any(|p| p.starts_with('.') || p == "__macosx");
    !hidden && [".jpg", ".jpeg", ".png", ".gif", ".webp", ".bmp"].iter().any(|e| lower.ends_with(e))
}

/// "page 2" goes before "page 10".
fn natural(name: &str) -> Vec<(u8, u64, String)> {
    let mut out = Vec::new();
    let mut rest = name;
    while !rest.is_empty() {
        let is_digit = rest.starts_with(|c: char| c.is_ascii_digit());
        let end = rest.find(|c: char| c.is_ascii_digit() != is_digit).unwrap_or(rest.len());
        let (part, after) = rest.split_at(end);
        out.push(if is_digit {
            (0, part.parse().unwrap_or(u64::MAX), String::new())
        } else {
            (1, 0, part.to_lowercase())
        });
        rest = after;
    }
    out
}

/// How many decoded pages are kept, for zoom and turning back.
const KEPT: usize = 3;

pub struct ComicBook {
    path: String,
    /// Names of the pictures, in reading order.
    names: Vec<String>,
    pub pages: Vec<PageSize>,
    ready: Mutex<Vec<(usize, std::sync::Arc<RgbaImage>)>>,
}

impl ComicBook {
    pub fn open(path: &str) -> Result<Self> {
        let mut archive = Archive::open(path)?;
        let mut found = Vec::new();
        let mut total = 0u64;
        while let Some(name) = archive.next() {
            if !is_page(&name) {
                continue;
            }
            // One damaged picture must not close the others.
            let bytes = archive.read().ok();
            total += bytes.as_ref().map_or(0, |b| b.len() as u64);
            if found.len() >= MOST_PAGES || total > LARGEST_BOOK {
                bail!(crate::format::TOO_LARGE);
            }
            let size = bytes.and_then(|b| picture::size(&b));
            found.push((name, size));
        }
        if found.is_empty() {
            bail!("There are no pictures in this archive.");
        }
        found.sort_by_cached_key(|(name, _)| natural(name));
        let pages = found
            .iter()
            .map(|(_, size)| {
                let (w, h) = size.unwrap_or((2, 3));
                PageSize { width: w.max(1) as f32, height: h.max(1) as f32 }
            })
            .collect();
        let names = found.into_iter().map(|(name, _)| name).collect();
        Ok(ComicBook { path: path.to_owned(), names, pages, ready: Mutex::default() })
    }

    fn bytes(&self, index: usize) -> Result<Vec<u8>> {
        let wanted = self.names.get(index).context("no such page")?;
        let mut archive = Archive::open(&self.path)?;
        while let Some(name) = archive.next() {
            if &name == wanted {
                return archive.read();
            }
        }
        bail!(crate::format::DAMAGED)
    }

    fn decoded(&self, index: usize) -> Result<std::sync::Arc<RgbaImage>> {
        let mut ready = self.ready.lock().unwrap_or_else(|e| e.into_inner());
        if let Some(at) = ready.iter().position(|(i, _)| *i == index) {
            let found = ready.remove(at);
            ready.push(found);
        } else {
            let image = picture::decode(&self.bytes(index)?)?.into_rgba8();
            if ready.len() == KEPT {
                ready.remove(0);
            }
            ready.push((index, std::sync::Arc::new(image)));
        }
        Ok(ready.last().context("no page")?.1.clone())
    }

    pub fn render(&self, index: u32, width: u32) -> Result<PageImage> {
        let size = self.pages.get(index as usize).context("no such page")?;
        let width = width.max(1);
        let height = (width as f32 * size.height / size.width).round().max(1.0) as u32;
        picture::check_pixels(width, height)?;
        self.render_part(index, width, Part { x: 0, y: 0, width, height })
    }

    pub fn render_part(&self, index: u32, width: u32, part: Part) -> Result<PageImage> {
        picture::check_pixels(part.width, part.height)?;
        let clock = Instant::now();
        let source = self.decoded(index as usize)?;
        // Source pixels for each pixel of the page at this width.
        let by = source.width() as f32 / width.max(1) as f32;
        let at = |v: u32, most: u32| ((v as f32 * by).round() as u32).min(most.saturating_sub(1));
        let (x, y) = (at(part.x, source.width()), at(part.y, source.height()));
        let w = ((part.width as f32 * by).round() as u32).clamp(1, source.width() - x);
        let h = ((part.height as f32 * by).round() as u32).clamp(1, source.height() - y);
        let cut = crop_imm(source.as_ref(), x, y, w, h);
        let filter = if by > 1.0 { FilterType::Lanczos3 } else { FilterType::CatmullRom };
        let scaled = resize(&*cut, part.width.max(1), part.height.max(1), filter);
        Ok(PageImage {
            width: scaled.width(),
            height: scaled.height(),
            bgra: false,
            pixels: scaled.into_raw(),
            render_us: clock.elapsed().as_micros() as u64,
        })
    }

    /// The first page is the cover.
    pub fn cover(&self) -> Option<Vec<u8>> {
        self.bytes(0).ok()
    }
}
