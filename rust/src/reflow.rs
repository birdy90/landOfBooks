//! Text of a PDF or DjVu book put back into paragraphs, to be set like any other text.
//! Pages only say where each word is, so lines and paragraphs are guessed from that.
//! Pictures and tables are lost.

use std::collections::{HashMap, HashSet};

use anyhow::{bail, Result};

use crate::book::{Align, Block, BlockKind, Chapter, Family, Len, Run};
use crate::epub::TocItem;
use crate::fb2::Fb2Book;
use crate::page::{OutlineItem, Word};

/// Pages in one chapter, so that only a part is laid out at a time.
const PAGES: usize = 10;

struct Line {
    text: String,
    left: f32,
    top: f32,
    right: f32,
    height: f32,
    /// The last word was broken with a hyphen.
    joins: bool,
}

struct Paragraph {
    text: String,
    is_heading: bool,
    joins: bool,
    /// Pages that begin in it or right before it.
    pages: Vec<usize>,
}

fn lines(words: Vec<Word>) -> Vec<Line> {
    let mut out: Vec<Line> = Vec::new();
    for w in words {
        let middle = (w.top + w.bottom) / 2.0;
        match out.last_mut() {
            Some(l) if middle > l.top && middle < l.top + l.height && w.left >= l.right - 0.02 => {
                if !l.joins {
                    l.text.push(' ');
                }
                l.text.push_str(&w.text);
                l.right = w.right;
                let bottom = (l.top + l.height).max(w.bottom);
                l.top = l.top.min(w.top);
                l.height = bottom - l.top;
                l.joins = w.joins;
            }
            _ => out.push(Line {
                text: w.text,
                left: w.left,
                top: w.top,
                right: w.right,
                height: w.bottom - w.top,
                joins: w.joins,
            }),
        }
    }
    out
}

fn median(mut all: Vec<f32>, at: f32) -> f32 {
    all.sort_by(f32::total_cmp);
    all.get(((all.len() as f32 - 1.0) * at) as usize).copied().unwrap_or_default()
}

/// What running headers and page numbers have in common from page to page.
fn shape(text: &str) -> String {
    text.chars().filter(|c| c.is_alphabetic()).flat_map(char::to_lowercase).collect()
}

fn is_margin(l: &Line) -> bool {
    l.top < 0.12 || l.top + l.height > 0.88
}

fn drop_headers(pages: &mut [Vec<Line>]) {
    let mut seen: HashMap<String, usize> = HashMap::new();
    for page in pages.iter() {
        let shapes: HashSet<String> = page.iter().filter(|l| is_margin(l)).map(|l| shape(&l.text)).collect();
        for s in shapes {
            *seen.entry(s).or_default() += 1;
        }
    }
    for page in pages.iter_mut() {
        // A page number often stands higher than the margin of a running header.
        let is_bare = |l: &Line| !l.text.chars().any(char::is_alphabetic);
        if page.last().is_some_and(|l| is_bare(l) && l.top > 0.8) {
            page.pop();
        }
        if page.first().is_some_and(|l| is_bare(l) && l.top < 0.2) {
            page.remove(0);
        }
        page.retain(|l| {
            if !is_margin(l) {
                return true;
            }
            let s = shape(&l.text);
            // No letters, or only those of a Roman numeral: a page number.
            let is_number = s.chars().all(|c| "ivxl".contains(c));
            !is_number && seen[&s] < 4
        });
    }
}

fn ends_sentence(text: &str) -> bool {
    text.trim_end_matches(['"', '”', '»', '’', ')']).ends_with(['.', '!', '?', ':', '…'])
}

/// Adds the lines of one chapter's pages.
fn paragraphs(pages: &[Vec<Line>], first: usize, usual: f32) -> Vec<Paragraph> {
    let mut out: Vec<Paragraph> = Vec::new();
    let mut waiting = Vec::new();
    // Whether the next line may go on with the last paragraph.
    let mut is_open = false;
    for (i, page) in pages.iter().enumerate() {
        waiting.push(first + i);
        let left = median(page.iter().map(|l| l.left).collect(), 0.3);
        let right = median(page.iter().map(|l| l.right).collect(), 0.9);
        let pitch = median(
            page.windows(2).map(|w| w[1].top - w[0].top).filter(|d| *d > 0.0).collect(),
            0.5,
        );
        let mut above: Option<&Line> = None;
        for line in page {
            let is_heading = line.height > usual * 1.25 && line.text.chars().count() < 100;
            let goes_on = is_open
                && !is_heading
                && match above {
                    // A new column.
                    Some(a) if line.top <= a.top => !ends_sentence(&a.text),
                    Some(a) => {
                        line.top - a.top < pitch * 1.5
                            && line.left - left < 0.015
                            && !(a.right < right - 0.08 && ends_sentence(&a.text))
                    }
                    // Over the edge of a page.
                    None => out.last().is_some_and(|p| !ends_sentence(&p.text)) && line.left - left < 0.015,
                };
            match out.last_mut() {
                Some(p) if goes_on || (is_heading && p.is_heading && above.is_some_and(|a| line.top - a.top < line.height * 2.0)) => {
                    let is_broken = p.joins
                        || (p.text.ends_with('-') && line.text.starts_with(char::is_lowercase));
                    if is_broken && p.text.ends_with('-') {
                        p.text.pop();
                    }
                    if !is_broken {
                        p.text.push(' ');
                    }
                    p.text.push_str(&line.text);
                    p.joins = line.joins;
                    // A page wholly inside this paragraph is found where it began.
                }
                _ => out.push(Paragraph {
                    text: line.text.clone(),
                    is_heading,
                    joins: line.joins,
                    pages: std::mem::take(&mut waiting),
                }),
            }
            is_open = !is_heading;
            above = Some(line);
        }
    }
    if let Some(last) = out.last_mut() {
        last.pages.append(&mut waiting);
    }
    out
}

fn block(p: Paragraph, follows_text: bool) -> Block {
    let size = if p.is_heading { 1.4 } else { 1.0 };
    Block {
        kind: BlockKind::Text,
        runs: vec![Run {
            text: p.text,
            size,
            weight: if p.is_heading { 700 } else { 400 },
            italic: false,
            family: Family::Serif,
            family_name: None,
            color: None,
            background: None,
            underline: false,
            strike: false,
            small_caps: false,
            letter_spacing: 0.0,
            shift: 0.0,
            href: None,
            note: false,
            image: None,
            image_width: 0.0,
            image_height: 0.0,
        }],
        align: if p.is_heading { Align::Left } else { Align::Justify },
        indent: Len { rem: if follows_text && !p.is_heading { 1.5 } else { 0.0 }, pct: 0.0 },
        space_before: if p.is_heading { 1.2 } else if follows_text { 0.0 } else { 0.6 },
        left: Len::default(),
        right: Len::default(),
        line_height: None,
        marker: None,
        page_break_before: false,
        keep_together: p.is_heading,
        keep_with_next: p.is_heading,
        image: None,
        image_width: 0,
        image_height: 0,
        image_css_width: None,
        rule: None,
        table: None,
        float: None,
        clear: false,
        boxes: Vec::new(),
        anchors: p.pages.iter().map(|n| format!("page-{n}")).collect(),
    }
}

/// `words` gives the words of each page.
pub fn reflow(
    count: usize,
    mut words: impl FnMut(u32) -> Result<Vec<Word>>,
    outline: Vec<OutlineItem>,
) -> Result<Fb2Book> {
    // One damaged page must not close the others.
    let mut pages: Vec<Vec<Line>> =
        (0..count).map(|i| lines(words(i as u32).unwrap_or_default())).collect();
    if pages.iter().all(Vec::is_empty) {
        bail!("This book has no text, only pictures of pages, so it cannot be reflowed.");
    }
    drop_headers(&mut pages);
    let usual = median(pages.iter().flatten().map(|l| l.height).collect(), 0.5);
    let mut chapters = Vec::new();
    // Pages with nothing on them are found where the next text is.
    let mut blank = Vec::new();
    for (n, chunk) in pages.chunks(PAGES).enumerate() {
        let mut found = paragraphs(chunk, n * PAGES, usual);
        let Some(first) = found.first_mut() else {
            blank.extend(n * PAGES..n * PAGES + chunk.len());
            continue;
        };
        first.pages.splice(0..0, blank.drain(..));
        let mut follows_text = false;
        let blocks = found
            .into_iter()
            .map(|p| {
                let is_heading = p.is_heading;
                let b = block(p, follows_text);
                follows_text = !is_heading;
                b
            })
            .collect();
        chapters.push(Chapter { blocks, ..Chapter::default() });
    }
    if let Some(last) = chapters.last_mut().and_then(|c| c.blocks.last_mut()) {
        last.anchors.extend(blank.iter().map(|n| format!("page-{n}")));
    }
    let toc = outline
        .into_iter()
        .map(|o| {
            let fragment = o.page.map(|p| format!("page-{p}"));
            let chapter = fragment.as_deref().and_then(|f| chapters.iter().position(|c| c.has_anchor(f)));
            TocItem { title: o.title, depth: o.depth, chapter: chapter.map(|c| c as u32), fragment }
        })
        .collect();
    Ok(Fb2Book::made(String::new(), String::new(), chapters, toc, None, Vec::new()))
}
