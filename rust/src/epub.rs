//! EPUB: spine, contents and styled chapters.

use std::collections::{HashMap, HashSet};
use std::sync::OnceLock;
use std::time::Instant;

use anyhow::{anyhow, ensure, Context, Result};
use rbook::Epub;

use crate::book::{each, flatten, flatten_from, Chapter, Env, FontFile};
use crate::format::DAMAGED;
use crate::fonts::{faces, restore, Face};
use crate::style::dom::{Document, NodeId};
use crate::style::{cascade, CssErrors};

pub struct EpubBook {
    epub: Epub,
    /// Decoded archive path of each spine item.
    pub spine: Vec<String>,
    /// The unique identifier, and for each obfuscated file how it was done.
    hidden: OnceLock<(String, HashMap<String, String>)>,
}

/// Where a link leads. All are `None` when it leads nowhere.
#[derive(Debug, Clone, Default)]
pub struct Target {
    pub chapter: Option<u32>,
    pub fragment: Option<String>,
    /// Outside the book.
    pub url: Option<String>,
}

pub fn outside(href: &str) -> Option<String> {
    let scheme = href.trim().split_once(':')?.0.to_ascii_lowercase();
    matches!(scheme.as_str(), "http" | "https" | "mailto").then(|| href.trim().to_owned())
}

#[derive(Debug, Clone)]
pub struct TocItem {
    pub title: String,
    pub depth: u32,
    /// Spine index, or `None` when the target is not in the spine.
    pub chapter: Option<u32>,
    pub fragment: Option<String>,
}

#[derive(Debug, Clone, Default)]
pub struct ChapterTimings {
    pub read_us: u64,
    pub parse_us: u64,
    pub cascade_us: u64,
    pub flatten_us: u64,
}

fn split_fragment(href: &str) -> (&str, Option<String>) {
    match href.split_once('#') {
        Some((p, f)) => (p, Some(f.to_owned())),
        None => (href, None),
    }
}

/// Resolve `href` against the file that contains it. Both are archive paths.
fn resolve(base: &str, href: &str) -> String {
    let (href, _) = split_fragment(href);
    let href = percent_decode(href);
    let mut parts: Vec<&str> = if href.starts_with('/') {
        vec![]
    } else {
        base.rsplit_once('/').map_or(vec![], |(d, _)| d.split('/').collect())
    };
    for p in href.split('/') {
        match p {
            "" | "." => {}
            ".." => {
                parts.pop();
            }
            p => parts.push(p),
        }
    }
    let path = parts.join("/");
    if base.starts_with('/') { format!("/{}", path.trim_start_matches('/')) } else { path }
}

fn percent_decode(s: &str) -> String {
    let b = s.as_bytes();
    let mut out = Vec::with_capacity(b.len());
    let mut i = 0;
    while i < b.len() {
        let hex = (b[i] == b'%').then(|| s.get(i + 1..i + 3)).flatten();
        if let Some(v) = hex.and_then(|h| u8::from_str_radix(h, 16).ok()) {
            out.push(v);
            i += 3;
        } else {
            out.push(b[i]);
            i += 1;
        }
    }
    String::from_utf8_lossy(&out).into_owned()
}

const MOST_CHAPTERS: usize = 10_000;
/// Style sheets of one chapter, and their size together.
const MOST_SHEETS: usize = 64;
const MOST_CSS: usize = 4 << 20;

/// Longer targets are read in their place.
const MAX_NOTE: usize = 2500;

/// Stands in for a chapter that cannot be read.
pub fn apology() -> Chapter {
    let text = "<html><body><p>This part of the book is damaged and cannot be shown.</p></body></html>";
    let mut doc = Document::parse(text).expect("is well formed");
    cascade(&mut doc, &[], false, None);
    flatten(&doc, &Env { size: &|_| None, fonts: &HashSet::new() })
}

fn is_block(name: &str) -> bool {
    matches!(name, "p" | "div" | "li" | "dd" | "aside" | "section" | "blockquote" | "td" | "dl" | "tr")
}

/// The element with the whole note, given the one with the id, which is often only a
/// number or an empty anchor.
fn note_root(doc: &Document, id: NodeId) -> NodeId {
    let holds_block = |n: NodeId| {
        (0..doc.nodes.len()).any(|c| c != n && is_block(doc.name(c)) && doc.is_inside(c, n))
    };
    let mut root = id;
    while !is_block(doc.name(root)) && !holds_block(root) {
        match doc.nodes[root].parent.filter(|&p| doc.element(p).is_some()) {
            Some(p) if doc.name(p) != "body" => root = p,
            _ => break,
        }
    }
    if doc.name(root) == "dt" { doc.nodes[root].parent.unwrap_or(root) } else { root }
}

/// A number or a sign without any words.
fn is_label(text: &str) -> bool {
    let text = text.trim();
    text.chars().count() <= 8 && !text.chars().any(char::is_alphabetic)
}

/// Takes away the number above a note: the reader has just clicked it.
pub fn drop_label(note: &mut Chapter) {
    while note.blocks.len() > 1
        && note.blocks[0].image.is_none()
        && is_label(&note.blocks[0].runs.iter().map(|r| r.text.as_str()).collect::<String>())
        && note.blocks[0].inner().next().is_none()
    {
        note.blocks.remove(0);
    }
    if let Some(first) = note.blocks.first_mut() {
        first.space_before = first.boxes.iter().filter(|b| b.is_first).map(|b| b.top).sum();
        first.page_break_before = false;
    }
}

/// The page of a fixed book when a file does not say its size.
const USUAL_PAGE: (f32, f32) = (1200.0, 1600.0);

fn used_fonts(chapter: &Chapter, faces: Vec<FontFile>) -> Vec<FontFile> {
    let mut used = HashSet::new();
    each(&chapter.blocks, &mut |b| used.extend(b.runs.iter().filter_map(|r| r.family_name.clone())));
    faces.into_iter().filter(|f| used.contains(&f.family)).collect()
}

impl EpubBook {
    pub fn open(path: &str) -> Result<Self> {
        crate::format::check_archive(path)?;
        let epub = Epub::open(path).map_err(|e| anyhow!("{e}")).context(DAMAGED)?;
        // Each file is one part of the book, however often the spine names it.
        let mut seen = HashSet::new();
        let spine: Vec<String> = epub
            .spine()
            .iter()
            .filter_map(|e| e.manifest_entry())
            .map(|m| m.href().decode().into_owned())
            .filter(|href| seen.insert(href.clone()))
            .take(MOST_CHAPTERS)
            .collect();
        ensure!(!spine.is_empty(), "This book has no pages.");
        Ok(EpubBook { epub, spine, hidden: OnceLock::new() })
    }

    pub fn title(&self) -> String {
        self.epub.metadata().title().map(|t| t.value().to_owned()).unwrap_or_default()
    }

    pub fn author(&self) -> String {
        let names: Vec<_> =
            self.epub.metadata().creators().map(|c| c.value().to_owned()).collect();
        names.join(", ")
    }

    pub fn toc(&self) -> Vec<TocItem> {
        let Some(root) = self.epub.toc().contents() else { return vec![] };
        root.flatten()
            .map(|e| {
                let raw = e.href().map(|h| h.decode().into_owned()).unwrap_or_default();
                let (path, fragment) = split_fragment(&raw);
                TocItem {
                    title: e.label().to_owned(),
                    depth: e.depth().saturating_sub(1) as u32,
                    chapter: self.spine.iter().position(|s| s == path).map(|i| i as u32),
                    fragment,
                }
            })
            .collect()
    }

    pub fn resource(&self, path: &str) -> Result<Vec<u8>> {
        self.epub.read_resource_bytes(path).map_err(|e| anyhow!("{path}: {e}"))
    }

    /// Bytes of an image referenced from a chapter.
    pub fn image(&self, chapter: usize, src: &str) -> Result<Vec<u8>> {
        self.resource(&resolve(&self.spine[chapter], src))
    }

    /// The cover picture, or the first picture of the opening pages.
    pub fn cover(&self) -> Option<Vec<u8>> {
        if let Some(e) = self.epub.manifest().cover_image() {
            if let Ok(bytes) = self.resource(&e.href().decode()) {
                return Some(bytes);
            }
        }
        (0..self.spine.len().min(3)).find_map(|i| {
            let (chapter, _) = self.chapter(i, false, None).ok()?;
            let src = chapter.first_image()?;
            self.image(i, src).ok()
        })
    }

    /// Length of each spine item in bytes, to estimate progress through the book.
    pub fn weights(&self) -> Vec<u32> {
        self.spine.iter().map(|p| self.resource(p).map_or(0, |b| b.len() as u32)).collect()
    }

    /// Adds a sheet and what it imports. A sheet counts once, however often it is named:
    /// sheets that import each other would otherwise grow without end.
    fn css(&self, path: &str, depth: usize, seen: &mut HashSet<String>, out: &mut Vec<(String, String)>) {
        if seen.len() >= MOST_SHEETS || !seen.insert(path.to_owned()) {
            return;
        }
        let Ok(bytes) = self.resource(path) else { return };
        let used: usize = out.iter().map(|(_, css)| css.len()).sum();
        if used.saturating_add(bytes.len()) > MOST_CSS {
            return;
        }
        let css = String::from_utf8_lossy(&bytes).into_owned();
        // Imported sheets come first so the importing sheet can override them.
        if depth < 4 {
            for rule in css.split("@import").skip(1) {
                let rule = rule.split(';').next().unwrap_or("");
                if let Some(href) = rule.split(['"', '\'', '(', ')']).map(str::trim).find(|s| {
                    s.ends_with(".css")
                }) {
                    self.css(&resolve(path, href), depth + 1, seen, out);
                }
            }
        }
        out.push((path.to_owned(), css));
    }

    /// Author style sheets of a chapter with their paths, in cascade order.
    pub fn style_sheets(&self, chapter: usize, doc: &Document) -> Vec<(String, String)> {
        let mut out = Vec::new();
        let mut seen = HashSet::new();
        for id in 0..doc.nodes.len() {
            match doc.name(id) {
                "style" => out.push((self.spine[chapter].clone(), doc.text_content(id))),
                "link" => {
                    let e = doc.element(id).unwrap();
                    let is_css = e.attr("rel").is_some_and(|r| {
                        r.eq_ignore_ascii_case("stylesheet")
                    });
                    if let (true, Some(href)) = (is_css, e.attr("href")) {
                        self.css(&resolve(&self.spine[chapter], href), 0, &mut seen, &mut out);
                    }
                }
                _ => {}
            }
        }
        out
    }

    pub fn chapter(
        &self,
        index: usize,
        book_styles: bool,
        errors: Option<&CssErrors>,
    ) -> Result<(Chapter, ChapterTimings)> {
        let path = self.spine.get(index).context("no such chapter")?;
        let mut t = ChapterTimings::default();
        let clock = Instant::now();
        let bytes = self.resource(path)?;
        t.read_us = clock.elapsed().as_micros() as u64;

        let clock = Instant::now();
        let mut doc = Document::parse(&String::from_utf8_lossy(&bytes))?;
        t.parse_us = clock.elapsed().as_micros() as u64;

        let clock = Instant::now();
        let (sheets, faces) = self.sheets_and_faces(index, &doc);
        cascade(&mut doc, &sheets, book_styles, errors);
        t.cascade_us = clock.elapsed().as_micros() as u64;

        let clock = Instant::now();
        let (sizes, families) = self.env(index, &faces, book_styles);
        let mut chapter = flatten(&doc, &Env { size: &sizes, fonts: &families });
        chapter.fonts = used_fonts(&chapter, faces);
        t.flatten_us = clock.elapsed().as_micros() as u64;
        Ok((chapter, t))
    }

    fn sheets_and_faces(&self, index: usize, doc: &Document) -> (Vec<String>, Vec<FontFile>) {
        let sheets = self.style_sheets(index, doc);
        let mut found: Vec<FontFile> = vec![];
        for (path, css) in &sheets {
            for Face { family, src } in faces(css) {
                let font = FontFile { family, path: resolve(path, &src) };
                if !found.contains(&font) {
                    found.push(font);
                }
            }
        }
        (sheets.into_iter().map(|s| s.1).collect(), found)
    }

    fn env<'a>(
        &'a self,
        index: usize,
        faces: &[FontFile],
        book_styles: bool,
    ) -> (impl Fn(&str) -> Option<(u32, u32)> + 'a, HashSet<String>) {
        let size = move |src: &str| crate::picture::size(&self.image(index, src).ok()?);
        let families = faces.iter().filter(|_| book_styles).map(|f| f.family.clone()).collect();
        (size, families)
    }

    /// Where a link in a chapter leads.
    pub fn target(&self, chapter: usize, href: &str) -> Target {
        if let Some(url) = outside(href) {
            return Target { url: Some(url), ..Target::default() };
        }
        let (path, fragment) = split_fragment(href);
        let found = if path.is_empty() {
            Some(chapter)
        } else {
            let path = resolve(&self.spine[chapter], path);
            self.spine.iter().position(|s| *s == path)
        };
        let fragment = fragment.map(|f| percent_decode(&f));
        Target { chapter: found.map(|c| c as u32), fragment, url: None }
    }

    /// The footnote a link leads to, or `None` when it is not one.
    pub fn note(&self, chapter: usize, href: &str, book_styles: bool) -> Result<Option<Chapter>> {
        let Target { chapter: Some(index), fragment: Some(id), .. } = self.target(chapter, href)
        else {
            return Ok(None);
        };
        let index = index as usize;
        let bytes = self.resource(&self.spine[index])?;
        let mut doc = Document::parse(&String::from_utf8_lossy(&bytes))?;
        let is_target = |&n: &NodeId| doc.element(n).and_then(|e| e.attr("id")) == Some(&id);
        let Some(found) = (0..doc.nodes.len()).find(is_target) else { return Ok(None) };
        let root = note_root(&doc, found);
        // Some books keep notes hidden until they are asked for.
        let show = "[data-lob-note], [data-lob-note] aside { display: block !important }".to_owned();
        doc.set_attr(root, "data-lob-note", "");
        let (mut sheets, faces) = self.sheets_and_faces(index, &doc);
        sheets.push(show);
        cascade(&mut doc, &sheets, book_styles, None);
        let (sizes, families) = self.env(index, &faces, book_styles);
        let env = Env { size: &sizes, fonts: &families };
        let mut note = flatten_from(&doc, &env, Some(root));
        if is_label(&note.text()) {
            // The number stands apart from the text that follows.
            let next = doc.nodes[root].parent.and_then(|p| {
                let all = &doc.nodes[p].children;
                all[doc.nodes[root].index + 1..].iter().copied().find(|&n| doc.element(n).is_some())
            });
            note = flatten_from(&doc, &env, next);
        }
        drop_label(&mut note);
        note.fonts = used_fonts(&note, faces);
        let length = note.text().chars().count();
        Ok((1..=MAX_NOTE).contains(&length).then_some(note))
    }

    /// Every file is one page with a size of its own, as in picture books and comics.
    pub fn is_fixed(&self) -> bool {
        let is_set = |doc: &Result<Document>, tag: &str, name: &str, value: &str| {
            doc.as_ref().is_ok_and(|doc| {
                doc.find_all(tag).any(|n| {
                    let e = doc.element(n).unwrap();
                    let is_named = ["property", "name"]
                        .iter()
                        .any(|a| e.attr(a) == Some(name));
                    let text = doc.text_content(n);
                    is_named && (text.trim() == value || e.attr("content") == Some(value))
                })
            })
        };
        let package = self.package();
        is_set(&package, "meta", "rendition:layout", "pre-paginated")
            || is_set(&package, "meta", "fixed-layout", "true")
            || is_set(
                &self.document("/META-INF/com.apple.ibooks.display-options.xml"),
                "option",
                "fixed-layout",
                "true",
            )
    }

    fn document(&self, path: &str) -> Result<Document> {
        Document::parse(&String::from_utf8_lossy(&self.resource(path)?))
    }

    fn package(&self) -> Result<Document> {
        let container = self.document("/META-INF/container.xml")?;
        let path = container
            .find_all("rootfile")
            .find_map(|n| container.element(n)?.attr("full-path").map(str::to_owned))
            .context("no package file")?;
        self.document(&format!("/{path}"))
    }

    /// Sizes of the pages of a fixed book.
    pub fn page_sizes(&self) -> Vec<(f32, f32)> {
        let mut usual = USUAL_PAGE;
        let size = |path: &String| crate::fixed::page_size(&self.document(path).ok()?);
        self.spine
            .iter()
            .map(|path| {
                usual = size(path).unwrap_or(usual);
                usual
            })
            .collect()
    }

    pub fn fixed_page(&self, index: usize) -> Result<crate::fixed::FixedPage> {
        let mut doc = self.document(self.spine.get(index).context("no such page")?)?;
        let (width, height) = crate::fixed::page_size(&doc).unwrap_or(USUAL_PAGE);
        let (sheets, faces) = self.sheets_and_faces(index, &doc);
        cascade(&mut doc, &sheets, true, None);
        let (sizes, families) = self.env(index, &faces, true);
        let env = Env { size: &sizes, fonts: &families };
        let parts = crate::fixed::place(&doc, &env, width, height);
        let mut fonts: Vec<FontFile> = vec![];
        for part in parts.iter().filter_map(|p| p.content.as_ref()) {
            for f in used_fonts(part, faces.clone()) {
                if !fonts.contains(&f) {
                    fonts.push(f);
                }
            }
        }
        Ok(crate::fixed::FixedPage { width, height, parts, fonts })
    }

    /// Bytes of a font named in [`Chapter::fonts`].
    pub fn font(&self, path: &str) -> Result<Vec<u8>> {
        let mut bytes = self.resource(path)?;
        let (id, files) = self.hidden.get_or_init(|| self.read_hidden().unwrap_or_default());
        if let Some(algorithm) = files.get(path.trim_start_matches('/')) {
            restore(&mut bytes, algorithm, id);
        }
        Ok(bytes)
    }

    fn read_hidden(&self) -> Result<(String, HashMap<String, String>)> {
        let doc = self.document("/META-INF/encryption.xml")?;
        let mut files = HashMap::new();
        for data in doc.find_all("encrypteddata") {
            let inside = |name: &str, attr: &str| {
                let mut all = doc.find_all(name).filter(|&n| doc.is_inside(n, data));
                all.find_map(|n| doc.element(n)?.attr(attr).map(str::to_owned))
            };
            let algorithm = inside("encryptionmethod", "algorithm");
            if let (Some(a), Some(uri)) = (algorithm, inside("cipherreference", "uri")) {
                files.insert(percent_decode(uri.trim_start_matches('/')), a);
            }
        }
        let package = self.package()?;
        let name = package
            .root_element()
            .and_then(|r| package.element(r)?.attr("unique-identifier"))
            .unwrap_or("");
        let id = package
            .find_all("identifier")
            .find(|&n| package.element(n).and_then(|e| e.attr("id")) == Some(name))
            .map(|n| package.text_content(n).trim().to_owned())
            .unwrap_or_default();
        Ok((id, files))
    }

    /// Source text of a chapter's body, for checking that nothing gets lost.
    pub fn source_text(&self, index: usize) -> Result<String> {
        let bytes = self.resource(&self.spine[index])?;
        let doc = Document::parse(&String::from_utf8_lossy(&bytes))?;
        let body = doc.find_all("body").next().context("no body")?;
        Ok(doc.text_content(body))
    }
}
