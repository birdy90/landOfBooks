//! FictionBook 2: the same block structure as EPUB, styled by the base sheet.

use anyhow::{anyhow, Result};
use base64::Engine;

use std::collections::{HashMap, HashSet};

use crate::book::{flatten, flatten_from, Chapter, Env};
use crate::style::cascade;
use crate::epub::{outside, Target, TocItem};
use crate::style::dom::{Document, NodeId, NodeKind};

pub struct Fb2Book {
    pub title: String,
    pub author: String,
    pub chapters: Vec<Chapter>,
    pub toc: Vec<TocItem>,
    cover: Option<String>,
    images: Vec<(String, Vec<u8>)>,
    /// Footnotes by id.
    notes: HashMap<String, Chapter>,
}

/// FB2 files are often windows-1251, so honor the XML declaration.
fn decode(bytes: &[u8]) -> String {
    let head = String::from_utf8_lossy(&bytes[..bytes.len().min(200)]).to_ascii_lowercase();
    let label = head
        .split_once("encoding=")
        .and_then(|(_, r)| r.get(1..))
        .and_then(|r| r.split(['"', '\'']).next())
        .unwrap_or("utf-8");
    let encoding = encoding_rs::Encoding::for_label(label.as_bytes()).unwrap_or(encoding_rs::UTF_8);
    encoding.decode(bytes).0.into_owned()
}

/// Some files keep chapter titles in plain paragraphs. Up to two short lines at the very
/// start that do not end like sentences are taken for a title.
fn opening(doc: &Document, section: NodeId) -> String {
    let lines = doc.nodes[section].children.iter().filter_map(|&c| match doc.name(c) {
        "p" | "subtitle" => {
            let text = doc.text_content(c);
            Some(text.split_whitespace().collect::<Vec<_>>().join(" ")).filter(|t| !t.is_empty())
        }
        "" | "empty-line" | "image" => None,
        _ => Some(".".to_owned()),
    });
    let is_title = |t: &String| {
        t.chars().count() <= 60 && t.contains(char::is_alphanumeric) && !t.ends_with(['.', ',', ';', ':', '…', '”', '"', '»'])
    };
    lines.take_while(is_title).take(2).collect::<Vec<_>>().join(". ")
}

/// FB2 has no table of contents; its nested sections with titles are one. Sections
/// without an id get one, so that they can be found after the book is cut up.
fn contents(doc: &mut Document) -> Vec<TocItem> {
    fn walk(doc: &Document, id: NodeId, depth: u32, out: &mut Vec<(NodeId, TocItem)>) {
        for &c in &doc.nodes[id].children {
            if doc.name(c) != "section" {
                continue;
            }
            let title = doc.nodes[c].children.iter().find(|&&t| doc.name(t) == "title");
            let title = title.map(|&t| {
                let lines = doc.nodes[t].children.iter().map(|&p| doc.text_content(p));
                let lines = lines.map(|l| l.split_whitespace().collect::<Vec<_>>().join(" "));
                lines.filter(|l| !l.is_empty()).collect::<Vec<_>>().join(". ")
            });
            let title = title.filter(|t| !t.is_empty()).unwrap_or_else(|| opening(doc, c));
            let inner = depth + u32::from(!title.is_empty());
            if !title.is_empty() {
                let fragment = doc.element(c).and_then(|e| e.attr("id")).map(str::to_owned);
                out.push((c, TocItem { title, depth, chapter: None, fragment }));
            }
            walk(doc, c, inner, out);
        }
    }
    let mut found = Vec::new();
    for body in doc.find_all("body").collect::<Vec<_>>() {
        // Bodies with a name hold notes.
        if doc.element(body).is_some_and(|e| e.attr("name").is_none()) {
            walk(doc, body, 0, &mut found);
        }
    }
    let fill = |(n, (id, mut item)): (usize, (NodeId, TocItem))| {
        if item.fragment.is_none() {
            let name = format!("lob-section-{n}");
            if let NodeKind::Element(e) = &mut doc.nodes[id].kind {
                e.attrs.push(("id".into(), name.clone()));
            }
            item.fragment = Some(name);
        }
        item
    };
    found.into_iter().enumerate().map(fill).collect()
}

impl Fb2Book {
    pub fn open(path: &str) -> Result<Self> {
        Self::parse(&crate::format::read_fb2(path)?)
    }

    /// A book made out of another format.
    pub(crate) fn made(
        title: String,
        author: String,
        chapters: Vec<Chapter>,
        toc: Vec<TocItem>,
        cover: Option<String>,
        images: Vec<(String, Vec<u8>)>,
    ) -> Self {
        Fb2Book { title, author, chapters, toc, cover, images, notes: HashMap::new() }
    }

    pub fn parse(bytes: &[u8]) -> Result<Self> {
        // "Too large" is said as it is; anything else means damage.
        let mut doc = Document::parse(&decode(bytes)).map_err(|e| {
            let is_large = e.to_string() == crate::format::TOO_LARGE;
            if is_large { e } else { e.context(crate::format::DAMAGED) }
        })?;
        let root = doc.root_element().unwrap();
        if doc.name(root) != "fictionbook" {
            return Err(anyhow!("not a FictionBook file"));
        }
        let info = doc.find_all("title-info").next();
        let field = |name: &str| {
            let info = info?;
            doc.nodes[info].children.iter().copied().find(|&c| doc.name(c) == name)
        };
        let squash = |s: String| s.split_whitespace().collect::<Vec<_>>().join(" ");
        let title = field("book-title").map(|n| squash(doc.text_content(n))).unwrap_or_default();
        let author = field("author")
            .map(|n| {
                ["first-name", "middle-name", "last-name"]
                    .iter()
                    .filter_map(|k| doc.nodes[n].children.iter().find(|&&c| doc.name(c) == *k))
                    .map(|&c| squash(doc.text_content(c)))
                    .collect::<Vec<_>>()
                    .join(" ")
            })
            .unwrap_or_default();
        let images: Vec<(String, Vec<u8>)> = doc
            .find_all("binary")
            .filter_map(|n| {
                let id = doc.element(n)?.attr("id")?.to_owned();
                let text: String = doc.text_content(n).split_whitespace().collect();
                let data = base64::engine::general_purpose::STANDARD.decode(text).ok()?;
                Some((id, data))
            })
            .collect();
        let cover = doc
            .find_all("coverpage")
            .next()
            .and_then(|c| doc.nodes[c].children.iter().find(|&&n| doc.name(n) == "image"))
            .and_then(|&n| doc.element(n)?.attr("href").map(str::to_owned));

        let mut toc = contents(&mut doc);

        // The whole book is one document. Its top sections start new pages, and that
        // is also where it is cut, so that only a part is laid out at a time. A book
        // wrapped in a single section is cut one level deeper.
        let body = doc.find_all("body").next();
        let sections = |n: usize| {
            doc.nodes[n].children.iter().copied().filter(|&c| doc.name(c) == "section")
        };
        let level = match body.map(|b| sections(b).collect::<Vec<_>>()).as_deref() {
            Some(&[only]) if sections(only).count() > 1 => "body > section > section",
            _ => "body > section",
        };
        let css = format!("{level}, body + body {{ break-before: page }}");
        cascade(&mut doc, &[css], true, None);
        let mut chapters = vec![Chapter::default()];
        let size = |src: &str| {
            let id = src.trim_start_matches('#');
            crate::picture::size(&images.iter().find(|(i, _)| i == id)?.1)
        };
        let env = Env { size: &size, fonts: &HashSet::new() };
        let mut notes = HashMap::new();
        for body in doc.find_all("body").filter(|&b| doc.element(b).unwrap().attr("name").is_some()) {
            for section in doc.find_all("section").filter(|&s| doc.is_inside(s, body)) {
                let Some(id) = doc.element(section).and_then(|e| e.attr("id")) else { continue };
                let mut note = flatten_from(&doc, &env, Some(section));
                crate::epub::drop_label(&mut note);
                notes.insert(id.to_owned(), note);
            }
        }
        let whole = flatten(&doc, &env);
        for block in whole.blocks {
            if block.page_break_before && !chapters.last().unwrap().blocks.is_empty() {
                chapters.push(Chapter::default());
            }
            chapters.last_mut().unwrap().blocks.push(block);
        }
        for item in &mut toc {
            let holds = |c: &Chapter| c.has_anchor(item.fragment.as_deref().unwrap_or(""));
            item.chapter = chapters.iter().position(holds).map(|i| i as u32);
        }
        for c in &mut chapters {
            c.boxes.clone_from(&whole.boxes);
        }
        Ok(Fb2Book { title, author, chapters, toc, cover, images, notes })
    }

    pub fn cover(&self) -> Option<Vec<u8>> {
        let first = || self.chapters[0].first_image();
        let href = self.cover.as_deref().or_else(first)?;
        self.image(href).map(<[u8]>::to_vec)
    }

    pub fn target(&self, href: &str) -> Target {
        if let Some(url) = outside(href) {
            return Target { url: Some(url), ..Target::default() };
        }
        let id = href.trim_start_matches('#');
        let chapter = self.chapters.iter().position(|c| c.has_anchor(id)).map(|c| c as u32);
        Target { chapter, fragment: Some(id.to_owned()), url: None }
    }

    pub fn note(&self, href: &str) -> Option<&Chapter> {
        self.notes.get(href.trim_start_matches('#'))
    }

    pub fn image(&self, href: &str) -> Option<&[u8]> {
        let id = href.trim_start_matches('#');
        self.images.iter().find(|(i, _)| i == id).map(|(_, d)| d.as_slice())
    }
}
