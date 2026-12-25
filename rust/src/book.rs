//! Reflowable content: a styled XML tree flattened into blocks that Flutter lays out.
//! EPUB and FB2 both end up here. All sizes are in rem (1.0 = the reader's font size).

use style::properties::ComputedValues;
use style::values::computed::font::{GenericFontFamily, SingleFontFamily};
use style::values::computed::{FontStyle, Length, LengthPercentage};
use style::values::generics::box_::{BaselineShift, BaselineShiftKeyword};
use style::values::generics::counters::{GenericContent, GenericContentItem};
use style::values::generics::font::LineHeight;
use style::values::generics::length::{GenericMargin, GenericMaxSize, GenericSize};
use style::values::specified::border::BorderStyle;
use style::values::specified::box_::{Clear, DisplayInside, DisplayOutside, Float};
use style::values::specified::text::{TextAlignKeyword, TextDecorationLine, TextTransformCase};

use crate::style::dom::{Document, NodeId, NodeKind};
use crate::style::{break_value, computed, pseudo, Pseudo, ROOT_PX, VIEWPORT_W};
use std::collections::HashSet;
use style::servo_arc::Arc;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Align {
    Left,
    Center,
    Right,
    Justify,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Family {
    Serif,
    Sans,
    Mono,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BlockKind {
    Text,
    Image,
    Rule,
    Table,
    /// Something that text flows around.
    Float,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LineKind {
    Solid,
    Dashed,
    Dotted,
    Double,
}

/// One side of a border. No line when `width` is zero.
#[derive(Debug, Clone, PartialEq)]
pub struct Border {
    pub width: f32,
    /// `None` means the text color.
    pub color: Option<u32>,
    pub kind: LineKind,
}

/// The look of an element with a background or a border.
#[derive(Debug, Clone, PartialEq)]
pub struct BoxStyle {
    pub background: Option<u32>,
    pub top: Border,
    pub right: Border,
    pub bottom: Border,
    pub left: Border,
    pub radius: f32,
}

/// An element with a background or a border that holds several blocks.
#[derive(Debug, Clone)]
pub struct BookBox {
    pub style: BoxStyle,
    /// The outer edges, from the edges of the column.
    pub left: Len,
    pub right: Len,
    /// From the last block to the lower edge.
    pub bottom: f32,
}

/// A block's part in a [`BookBox`].
#[derive(Debug, Clone)]
pub struct BoxPart {
    /// Position in [`Chapter::boxes`].
    pub id: u32,
    pub is_first: bool,
    /// From the upper edge of the box to the block, when it is the first one.
    pub top: f32,
}

/// A horizontal length: `rem` plus a share of the column width.
#[derive(Debug, Clone, Copy, PartialEq, Default)]
pub struct Len {
    pub rem: f32,
    pub pct: f32,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Run {
    pub text: String,
    pub size: f32,
    pub weight: u16,
    pub italic: bool,
    pub family: Family,
    /// First named family the book asks for, for embedded fonts.
    pub family_name: Option<String>,
    /// ARGB. `None` means the theme's text color.
    pub color: Option<u32>,
    pub background: Option<u32>,
    pub underline: bool,
    pub strike: bool,
    pub small_caps: bool,
    pub letter_spacing: f32,
    /// Upwards shift in rem, for superscript and subscript.
    pub shift: f32,
    pub href: Option<String>,
    /// The link leads to a footnote.
    pub note: bool,
    /// A small picture inside the line, with its size in rem.
    pub image: Option<String>,
    pub image_width: f32,
    pub image_height: f32,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum VAlign {
    Top,
    Middle,
    Bottom,
}

/// A table cell, or the inside of a floating element.
#[derive(Debug, Clone)]
pub struct Cell {
    pub blocks: Vec<Block>,
    pub style: Option<BoxStyle>,
    pub pad_top: f32,
    pub pad_right: f32,
    pub pad_bottom: f32,
    pub pad_left: f32,
    pub width: Option<Len>,
    pub valign: VAlign,
    pub column: u32,
    pub colspan: u32,
    pub rowspan: u32,
}

#[derive(Debug, Clone)]
pub struct Row {
    pub cells: Vec<Cell>,
}

#[derive(Debug, Clone)]
pub struct Table {
    pub columns: u32,
    pub rows: Vec<Row>,
    pub width: Option<Len>,
    pub style: Option<BoxStyle>,
    pub centered: bool,
    /// Between the cells; zero when their borders are merged.
    pub spacing: f32,
}

#[derive(Debug, Clone)]
pub struct Frame {
    pub on_left: bool,
    pub cell: Cell,
    /// A big first letter, to be lined up with the lines beside it.
    pub is_initial: bool,
    pub margin_top: f32,
    pub margin_right: f32,
    pub margin_bottom: f32,
    pub margin_left: f32,
}

#[derive(Debug, Clone)]
pub struct Block {
    pub kind: BlockKind,
    pub runs: Vec<Run>,
    pub align: Align,
    pub indent: Len,
    /// Space above, already collapsed with the previous block.
    pub space_before: f32,
    pub left: Len,
    pub right: Len,
    /// Multiple of the font size, or `None` for the reader's default.
    pub line_height: Option<f32>,
    /// List bullet or number.
    pub marker: Option<String>,
    pub page_break_before: bool,
    pub keep_together: bool,
    pub keep_with_next: bool,
    pub image: Option<String>,
    /// Pixel size of the picture; zero when it cannot be read.
    pub image_width: u32,
    pub image_height: u32,
    /// Width the book asks for, if any.
    pub image_css_width: Option<Len>,
    /// The line of a rule, if the book sets one.
    pub rule: Option<Border>,
    pub table: Option<Table>,
    pub float: Option<Frame>,
    /// Starts below anything that floats.
    pub clear: bool,
    /// Boxes around this block, the outermost first.
    pub boxes: Vec<BoxPart>,
    /// Element ids that start at this block, for links and the table of contents.
    pub anchors: Vec<String>,
}

/// A font that comes with the book.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FontFile {
    /// As in [`Run::family_name`].
    pub family: String,
    pub path: String,
}

#[derive(Debug, Clone, Default)]
pub struct Chapter {
    pub blocks: Vec<Block>,
    pub boxes: Vec<BookBox>,
    /// The fonts this chapter uses.
    pub fonts: Vec<FontFile>,
}

impl Block {
    /// Blocks of table cells or of a floating element.
    pub fn inner(&self) -> impl Iterator<Item = &Vec<Block>> {
        let cells = self.table.iter().flat_map(|t| &t.rows).flat_map(|r| &r.cells);
        cells.chain(self.float.iter().map(|f| &f.cell)).map(|c| &c.blocks)
    }

    pub fn inner_mut(&mut self) -> impl Iterator<Item = &mut Vec<Block>> {
        let cells = self.table.iter_mut().flat_map(|t| &mut t.rows).flat_map(|r| &mut r.cells);
        cells.chain(self.float.iter_mut().map(|f| &mut f.cell)).map(|c| &mut c.blocks)
    }
}

/// Calls `f` with every block, those inside tables and floats included, in reading order.
pub fn each<'a>(blocks: &'a [Block], f: &mut impl FnMut(&'a Block)) {
    for b in blocks {
        f(b);
        for inner in b.inner() {
            each(inner, f);
        }
    }
}

pub fn each_mut(blocks: &mut [Block], f: &mut impl FnMut(&mut Block)) {
    for b in blocks {
        f(b);
        for inner in b.inner_mut() {
            each_mut(inner, f);
        }
    }
}

impl Chapter {
    pub fn text(&self) -> String {
        let mut out = String::new();
        each(&self.blocks, &mut |b| b.runs.iter().for_each(|r| out.push_str(&r.text)));
        out
    }

    pub fn has_anchor(&self, id: &str) -> bool {
        let mut found = false;
        each(&self.blocks, &mut |b| found |= b.anchors.iter().any(|a| a == id));
        found
    }

    pub fn first_image(&self) -> Option<&str> {
        let mut found = None;
        each(&self.blocks, &mut |b| found = found.or(b.image.as_deref()));
        found
    }
}

/// What the book has besides the document.
pub struct Env<'a> {
    /// Pixel size of a picture, if it can be read.
    pub size: &'a dyn Fn(&str) -> Option<(u32, u32)>,
    /// Families that come with the book, in lower case.
    pub fonts: &'a HashSet<String>,
}

pub fn flatten(doc: &Document, env: &Env) -> Chapter {
    flatten_from(doc, env, doc.root_element())
}

/// Only what is inside `root`.
pub fn flatten_from(doc: &Document, env: &Env, root: Option<NodeId>) -> Chapter {
    run(doc, env, root, false)
}

/// What is in the flow of an element that has a fixed place itself. Elements placed over
/// it are left out.
pub fn flatten_fixed(doc: &Document, env: &Env, root: NodeId, is_drawn: bool) -> Chapter {
    let mut chapter = run(doc, env, Some(root), true);
    // Its own box is as tall as the page says and is drawn separately.
    let has_box = computed(doc, root).and_then(|s| decoration(&s)).is_some();
    if is_drawn && has_box && !chapter.boxes.is_empty() {
        let s = &mut chapter.boxes[0].style;
        s.background = None;
        for side in [&mut s.top, &mut s.right, &mut s.bottom, &mut s.left] {
            side.width = 0.0;
        }
    }
    chapter
}

fn run(doc: &Document, env: &Env, root: Option<NodeId>, is_fixed: bool) -> Chapter {
    let flow = Flow::default();
    let mut f = Flattener { doc, env, boxes: vec![], first_letter: None, flow, is_fixed };
    if let Some(root) = root {
        f.block(root, &Ctx::default());
    }
    f.flush();
    Chapter { blocks: f.flow.out, boxes: f.boxes, fonts: vec![] }
}

#[derive(Clone, Default)]
struct Ctx {
    left: Len,
    right: Len,
    keep_together: bool,
    keep_with_next: bool,
    href: Option<String>,
    is_noteref: bool,
    shift: f32,
    background: Option<u32>,
    underline: bool,
    strike: bool,
}

struct Flattener<'a> {
    doc: &'a Document,
    env: &'a Env<'a>,
    boxes: Vec<BookBox>,
    /// Style of the first letter of the block that begins.
    first_letter: Option<Arc<ComputedValues>>,
    flow: Flow,
    /// The page is made of positioned elements, and this is one of them.
    is_fixed: bool,
}

/// A sequence of blocks one under another: the chapter, a cell or a floating element.
#[derive(Default)]
struct Flow {
    out: Vec<Block>,
    current: Option<Block>,
    /// Collapsed margin waiting for the next block.
    space: f32,
    break_next: bool,
    clear_next: bool,
    marker: Option<String>,
    anchors: Vec<String>,
    open: Vec<OpenBox>,
}

struct OpenBox {
    id: u32,
    /// The space above the box itself.
    outside: f32,
    has_blocks: bool,
}

fn rem(l: Length) -> f32 {
    l.px() / ROOT_PX
}

fn split(lp: &LengthPercentage) -> Len {
    let zero = lp.resolve(Length::new(0.0));
    let full = lp.resolve(Length::new(100.0));
    Len { rem: rem(zero), pct: (full.px() - zero.px()) / 100.0 }
}

fn margin(m: &GenericMargin<LengthPercentage>) -> Len {
    match m {
        GenericMargin::LengthPercentage(lp) => split(lp),
        _ => Len::default(),
    }
}

fn vertical(l: Len) -> f32 {
    l.rem + l.pct * VIEWPORT_W / ROOT_PX
}

fn add(a: Len, b: Len) -> Len {
    Len { rem: a.rem + b.rem, pct: a.pct + b.pct }
}

fn scale(a: Len, by: f32) -> Len {
    Len { rem: a.rem * by, pct: a.pct * by }
}

fn just(rem: f32) -> Len {
    Len { rem, pct: 0.0 }
}

/// A share of `whole` instead of the full column. Percent of percent is close enough
/// for `rem` parts, which are small.
fn within(l: Len, whole: Len) -> Len {
    Len { rem: l.rem + l.pct * whole.rem, pct: l.pct * whole.pct }
}

/// Black is what books say when they mean "default".
fn own_color(c: &style::color::AbsoluteColor) -> Option<u32> {
    Some(argb(c)).filter(|&c| c != 0xFF00_0000)
}

pub fn decoration(s: &ComputedValues) -> Option<BoxStyle> {
    let text = s.slow_clone_color();
    let side = |width: app_units::Au, style: BorderStyle, color: &style::values::computed::Color| {
        let is_drawn = !matches!(style, BorderStyle::None | BorderStyle::Hidden) && width.0 > 0;
        let color = color.resolve_to_absolute(&text);
        Border {
            width: if is_drawn && !color.is_transparent() { width.to_f32_px() / ROOT_PX } else { 0.0 },
            color: own_color(&color),
            kind: match style {
                BorderStyle::Dashed => LineKind::Dashed,
                BorderStyle::Dotted => LineKind::Dotted,
                BorderStyle::Double => LineKind::Double,
                _ => LineKind::Solid,
            },
        }
    };
    let background = s.slow_clone_background_color().resolve_to_absolute(&text);
    let b = BoxStyle {
        background: (!background.is_transparent()).then(|| argb(&background)),
        top: side(s.slow_clone_border_top_width().0, s.slow_clone_border_top_style(), &s.slow_clone_border_top_color()),
        right: side(s.slow_clone_border_right_width().0, s.slow_clone_border_right_style(), &s.slow_clone_border_right_color()),
        bottom: side(s.slow_clone_border_bottom_width().0, s.slow_clone_border_bottom_style(), &s.slow_clone_border_bottom_color()),
        left: side(s.slow_clone_border_left_width().0, s.slow_clone_border_left_style(), &s.slow_clone_border_left_color()),
        radius: rem(s.slow_clone_border_top_left_radius().0.width.0.resolve(Length::new(0.0))),
    };
    let has_line = [&b.top, &b.right, &b.bottom, &b.left].iter().any(|l| l.width > 0.0);
    (has_line || b.background.is_some()).then_some(b)
}

fn css_width(s: &ComputedValues) -> Option<Len> {
    match s.slow_clone_width() {
        GenericSize::LengthPercentage(w) => Some(split(&w.0)),
        _ => None,
    }
}

fn is_auto(m: &GenericMargin<LengthPercentage>) -> bool {
    matches!(m, GenericMargin::Auto)
}

/// Text that the style adds around an element. Counters are left out.
fn generated(s: &ComputedValues) -> String {
    let GenericContent::Items(all) = s.slow_clone_content() else { return String::new() };
    all.items[..all.alt_start.min(all.items.len())]
        .iter()
        .map(|i| match i {
            GenericContentItem::String(t) => t.to_string(),
            GenericContentItem::OpenQuote => "“".into(),
            GenericContentItem::CloseQuote => "”".into(),
            _ => String::new(),
        })
        .collect()
}

/// Length of the first letter with the punctuation before it.
fn initial_len(text: &str) -> usize {
    let mut end = 0;
    for (i, c) in text.char_indices() {
        end = i + c.len_utf8();
        if c.is_alphanumeric() {
            return end;
        }
        if c.is_whitespace() || i > 8 {
            return 0;
        }
    }
    end
}

fn argb(c: &style::color::AbsoluteColor) -> u32 {
    let c = c.to_color_space(style::color::ColorSpace::Srgb);
    let [r, g, b, _] = *c.raw_components();
    let byte = |v: f32| (v.clamp(0.0, 1.0) * 255.0).round() as u32;
    byte(c.alpha) << 24 | byte(r) << 16 | byte(g) << 8 | byte(b)
}

fn forces_page(v: &str) -> bool {
    matches!(v, "always" | "page" | "left" | "right" | "recto" | "verso")
}

impl<'a> Flattener<'a> {
    /// Runs `f` with a flow of its own and returns its blocks.
    fn nested(&mut self, f: impl FnOnce(&mut Self)) -> Vec<Block> {
        let outer = std::mem::take(&mut self.flow);
        f(self);
        self.flush();
        let inner = std::mem::replace(&mut self.flow, outer);
        match &mut self.flow.current {
            Some(b) => b.anchors.extend(inner.anchors),
            None => self.flow.anchors.extend(inner.anchors),
        }
        inner.out
    }

    fn flush(&mut self) {
        let Some(mut b) = self.flow.current.take() else { return };
        // Trailing collapsible space never shows.
        if let Some(last) = b.runs.last_mut() {
            if last.text.ends_with(' ') {
                last.text.pop();
            }
        }
        b.runs.retain(|r| !r.text.is_empty() || r.image.is_some());
        if b.kind == BlockKind::Text && b.runs.is_empty() {
            // Give the space and anchors back to whatever comes next.
            self.flow.space = self.flow.space.max(b.space_before);
            self.flow.break_next |= b.page_break_before;
            self.flow.anchors.splice(0..0, b.anchors);
            self.flow.marker = self.flow.marker.take().or(b.marker);
            self.flow.clear_next |= b.clear;
            for part in b.boxes.iter().filter(|p| p.is_first) {
                if let Some(o) = self.flow.open.iter_mut().find(|o| o.id == part.id) {
                    o.has_blocks = false;
                }
            }
            return;
        }
        self.flow.out.push(b);
    }

    fn new_block(&mut self, kind: BlockKind, s: &ComputedValues, cx: &Ctx) -> Block {
        let align = match s.slow_clone_text_align() {
            TextAlignKeyword::Center | TextAlignKeyword::MozCenter => Align::Center,
            TextAlignKeyword::Right | TextAlignKeyword::End | TextAlignKeyword::MozRight => {
                Align::Right
            }
            TextAlignKeyword::Justify => Align::Justify,
            _ => Align::Left,
        };
        let font_px = s.slow_clone_font_size().computed_size().px();
        let line_height = match s.slow_clone_line_height() {
            LineHeight::Normal => None,
            LineHeight::Number(n) => Some(n.0),
            LineHeight::Length(l) if font_px > 0.0 => Some(l.0.px() / font_px),
            LineHeight::Length(_) => None,
        };
        let space_before = std::mem::take(&mut self.flow.space);
        let boxes = self.flow.open.iter_mut().map(|o| {
            let is_first = !std::mem::replace(&mut o.has_blocks, true);
            BoxPart { id: o.id, is_first, top: if is_first { space_before - o.outside } else { 0.0 } }
        });
        let boxes = boxes.collect();
        Block {
            kind,
            runs: vec![],
            align,
            indent: split(&s.slow_clone_text_indent().length),
            space_before,
            left: cx.left,
            right: cx.right,
            line_height,
            marker: self.flow.marker.take(),
            page_break_before: std::mem::take(&mut self.flow.break_next),
            keep_together: cx.keep_together,
            keep_with_next: cx.keep_with_next,
            image: None,
            image_width: 0,
            image_height: 0,
            image_css_width: None,
            rule: None,
            table: None,
            float: None,
            clear: std::mem::take(&mut self.flow.clear_next),
            boxes,
            anchors: std::mem::take(&mut self.flow.anchors),
        }
    }

    fn block(&mut self, id: NodeId, cx: &Ctx) {
        let Some(s) = computed(self.doc, id) else { return };
        if s.slow_clone_display().is_none() {
            return;
        }
        self.flush();
        self.anchor(id);
        let name = self.doc.name(id);
        // The reader has margins and a background of its own.
        let is_page = matches!(name, "html" | "body" | "fictionbook");

        let before = break_value(&s, "before");
        let after = break_value(&s, "after");
        let inside = break_value(&s, "inside");
        self.flow.break_next |= forces_page(&before) && !self.flow.out.is_empty();
        self.flow.clear_next |= s.slow_clone_clear() != Clear::None;

        let m = s.get_margin();
        let p = s.get_padding();
        let decoration = if is_page || name == "table" || name == "hr" { None } else { decoration(&s) };
        let line = |f: fn(&BoxStyle) -> &Border| decoration.as_ref().map_or(0.0, |d| f(d).width);
        let mut inner = cx.clone();
        inner.keep_together |= inside.starts_with("avoid");
        inner.keep_with_next |= after.starts_with("avoid");
        let (mut left, mut right) = (cx.left, cx.right);
        if !is_page {
            left = add(left, margin(&m.margin_left));
            right = add(right, margin(&m.margin_right));
        }
        let pad_left = add(split(&p.padding_left.0), just(line(|d| &d.left)));
        let pad_right = add(split(&p.padding_right.0), just(line(|d| &d.right)));
        let limit = match s.slow_clone_max_width() {
            GenericMaxSize::LengthPercentage(w) => Some(split(&w.0)),
            _ => None,
        };
        // What is left of the column goes to the margins that ask for it.
        if let (Some(w), false, false) = (css_width(&s).or(limit), is_page, name == "table") {
            let whole = add(Len { rem: 0.0, pct: 1.0 }, scale(add(cx.left, cx.right), -1.0));
            let mut taken = add(within(w, whole), add(margin(&m.margin_left), margin(&m.margin_right)));
            if name != "hr" {
                taken = add(taken, add(pad_left, pad_right));
            }
            let free = add(whole, scale(taken, -1.0));
            let is_wide = free.rem <= 0.0 && free.pct <= 0.0;
            match (is_auto(&m.margin_left), is_auto(&m.margin_right)) {
                _ if is_wide => {}
                (true, true) => {
                    left = add(left, scale(free, 0.5));
                    right = add(right, scale(free, 0.5));
                }
                (true, false) => left = add(left, free),
                _ => right = add(right, free),
            }
        }
        inner.left = add(left, pad_left);
        inner.right = add(right, pad_right);

        if !is_page {
            self.flow.space = self.flow.space.max(vertical(margin(&m.margin_top)));
        }
        let opened = decoration.clone().map(|style| {
            let id = self.boxes.len() as u32;
            self.boxes.push(BookBox { style, left, right, bottom: 0.0 });
            self.flow.open.push(OpenBox { id, outside: self.flow.space, has_blocks: false });
            id
        });
        if !is_page {
            self.flow.space += vertical(split(&p.padding_top.0)) + line(|d| &d.top);
        }

        if name == "hr" {
            let own = self::decoration(&s);
            let line = own.as_ref().and_then(|d| {
                let sides = [&d.top, &d.bottom, &d.left];
                sides.into_iter().find(|b| b.width > 0.0).cloned()
            });
            let filled = own.and_then(|d| d.background).map(|c| Border {
                width: 1.0 / ROOT_PX,
                color: Some(c),
                kind: LineKind::Solid,
            });
            let mut b = self.new_block(BlockKind::Rule, &s, &inner);
            b.rule = line.or(filled);
            self.flow.out.push(b);
        }
        if s.slow_clone_display().is_list_item() {
            self.flow.marker = Some(self.list_marker(id, &s));
        }

        let produced = self.flow.out.len();
        if name == "table" {
            self.table(id, &s, &inner);
        } else {
            let outer_letter = self.first_letter.take();
            self.first_letter = pseudo(self.doc, id, Pseudo::FirstLetter).or(outer_letter);
            self.generated(id, Pseudo::Before, &inner);
            self.children(id, &s, &inner);
            self.generated(id, Pseudo::After, &inner);
            self.flush();
            self.first_letter = None;
        }

        // An empty box with a height, such as `.empty-line`, is just space, and one with
        // a border is a rule.
        if self.flow.out.len() == produced && name != "hr" {
            let edge = decoration.as_ref().and_then(|d| {
                [&d.top, &d.bottom].into_iter().find(|b| b.width > 0.0).cloned()
            });
            if let Some(edge) = edge {
                let mut b = self.new_block(BlockKind::Rule, &s, &inner);
                b.rule = Some(edge);
                b.boxes.retain(|p| Some(p.id) != opened);
                self.flow.out.push(b);
            } else if let GenericSize::LengthPercentage(h) = s.slow_clone_height() {
                self.flow.space += rem(h.0.resolve(Length::new(0.0)));
            }
        }
        if is_page {
            return;
        }
        let below = vertical(margin(&m.margin_bottom));
        self.flow.space += vertical(split(&p.padding_bottom.0)) + line(|d| &d.bottom);
        if let Some(id) = opened {
            self.boxes[id as usize].bottom = self.flow.space;
            self.flow.open.pop();
            self.flow.space += below;
        } else {
            self.flow.space = self.flow.space.max(below);
        }
        self.flow.break_next |= forces_page(&after);
    }

    /// Text of `::before` or `::after`.
    fn generated(&mut self, id: NodeId, which: Pseudo, cx: &Ctx) {
        let Some(s) = pseudo(self.doc, id, which) else { return };
        let text = generated(&s);
        if text.trim().is_empty() || s.slow_clone_display().is_none() {
            return;
        }
        let is_block = s.slow_clone_display().outside() == DisplayOutside::Block;
        if is_block {
            self.flush();
        }
        self.push_text(&text, &s, cx);
        if is_block {
            self.flush();
        }
    }

    fn cell(&mut self, id: NodeId, s: &ComputedValues, cx: &Ctx) -> Cell {
        let style = decoration(s);
        let line = |f: fn(&BoxStyle) -> &Border| style.as_ref().map_or(0.0, |d| f(d).width);
        let p = s.get_padding();
        let pad = |l: &LengthPercentage| vertical(split(l));
        let cx = Ctx { left: Len::default(), right: Len::default(), ..cx.clone() };
        let blocks = self.nested(|f| {
            f.anchor(id);
            f.generated(id, Pseudo::Before, &cx);
            f.children(id, s, &cx);
            f.generated(id, Pseudo::After, &cx);
        });
        Cell {
            blocks,
            pad_top: pad(&p.padding_top.0) + line(|d| &d.top),
            pad_right: pad(&p.padding_right.0) + line(|d| &d.right),
            pad_bottom: pad(&p.padding_bottom.0) + line(|d| &d.bottom),
            pad_left: pad(&p.padding_left.0) + line(|d| &d.left),
            style,
            width: css_width(s),
            valign: VAlign::Top,
            column: 0,
            colspan: 1,
            rowspan: 1,
        }
    }

    fn table(&mut self, id: NodeId, s: &ComputedValues, cx: &Ctx) {
        fn rows(doc: &Document, id: NodeId, out: &mut Vec<NodeId>, rest: &mut Vec<NodeId>) {
            for &c in &doc.nodes[id].children {
                match doc.name(c) {
                    "tr" => out.push(c),
                    "thead" | "tbody" | "tfoot" => rows(doc, c, out, rest),
                    "" => {
                        if !doc.text_content(c).trim().is_empty() {
                            rest.push(c);
                        }
                    }
                    "colgroup" | "col" => {}
                    _ => rest.push(c),
                }
            }
        }
        let (mut found, mut rest) = (vec![], vec![]);
        rows(self.doc, id, &mut found, &mut rest);
        // The caption, and anything that should not be here.
        for c in rest {
            match &self.doc.nodes[c].kind {
                NodeKind::Text(t) => self.text(t, s, cx),
                _ => self.element(c, s, cx),
            }
        }
        self.flush();

        let mut table = Table {
            columns: 0,
            rows: vec![],
            width: css_width(s),
            style: decoration(s),
            centered: {
                let m = s.get_margin();
                is_auto(&m.margin_left) && is_auto(&m.margin_right)
            },
            spacing: match s.slow_clone_border_collapse() {
                style::computed_values::border_collapse::T::Collapse => 0.0,
                _ => s.slow_clone_border_spacing().0.width.0.px() / ROOT_PX,
            },
        };
        // How many more rows each column is taken by a cell from above.
        let mut taken: Vec<u32> = vec![];
        let count = found.len();
        for (r, tr) in found.into_iter().enumerate() {
            let Some(row_style) = computed(self.doc, tr) else { continue };
            if row_style.slow_clone_display().is_none() {
                continue;
            }
            self.anchor(tr);
            let row_box = decoration(&row_style);
            let mut row = Row { cells: vec![] };
            let mut column = 0;
            let mut next = taken.iter().map(|n| n.saturating_sub(1)).collect::<Vec<_>>();
            for &td in &self.doc.nodes[tr].children {
                if !matches!(self.doc.name(td), "td" | "th") {
                    continue;
                }
                let Some(cell_style) = computed(self.doc, td) else { continue };
                if cell_style.slow_clone_display().is_none() {
                    continue;
                }
                let e = self.doc.element(td).unwrap();
                let span = |name| {
                    e.attr(name).and_then(|v| v.trim().parse::<u32>().ok()).unwrap_or(1).max(1)
                };
                while taken.get(column).is_some_and(|&n| n > 0) {
                    column += 1;
                }
                let mut cell = self.cell(td, &cell_style, cx);
                cell.column = column as u32;
                cell.colspan = span("colspan").min(100);
                cell.rowspan = span("rowspan").min((count - r) as u32);
                cell.valign = match e.attr("valign").unwrap_or("") {
                    "top" => VAlign::Top,
                    "bottom" => VAlign::Bottom,
                    "middle" => VAlign::Middle,
                    _ => vertical_align(&cell_style),
                };
                if let (None, Some(b)) = (cell.style.as_ref().and_then(|c| c.background), &row_box) {
                    let plain = Border { width: 0.0, color: None, kind: LineKind::Solid };
                    let own = cell.style.get_or_insert(BoxStyle {
                        background: None,
                        top: b.top.clone(),
                        right: plain.clone(),
                        bottom: b.bottom.clone(),
                        left: plain,
                        radius: 0.0,
                    });
                    own.background = b.background;
                }
                let end = column + cell.colspan as usize;
                next.resize(next.len().max(end), 0);
                next[column..end].fill(cell.rowspan - 1);
                column = end;
                row.cells.push(cell);
            }
            taken = next;
            table.columns = table.columns.max(taken.len() as u32).max(column as u32);
            table.rows.push(row);
        }
        if table.columns > 0 {
            let mut b = self.new_block(BlockKind::Table, s, cx);
            b.table = Some(table);
            self.flow.out.push(b);
        }
    }

    /// Puts something that floats before the text around it.
    fn float(&mut self, cell: Cell, is_initial: bool, s: &ComputedValues, cx: &Ctx) {
        if cell.blocks.is_empty() {
            return;
        }
        let m = s.get_margin();
        let side = |l: &GenericMargin<LengthPercentage>| vertical(margin(l)).max(0.0);
        let frame = Frame {
            on_left: !matches!(s.slow_clone_float(), Float::Right | Float::InlineEnd),
            cell,
            is_initial,
            margin_top: side(&m.margin_top),
            margin_right: side(&m.margin_right),
            margin_bottom: side(&m.margin_bottom),
            margin_left: side(&m.margin_left),
        };
        let current = self.flow.current.take();
        if let Some(c) = &current {
            self.flow.space = c.space_before;
        }
        let mut b = self.new_block(BlockKind::Float, s, cx);
        b.float = Some(frame);
        if let Some(mut c) = current {
            b.page_break_before |= std::mem::take(&mut c.page_break_before);
            b.clear |= std::mem::take(&mut c.clear);
            c.space_before = 0.0;
            // The box now begins with what floats.
            for (own, first) in b.boxes.iter_mut().zip(&mut c.boxes) {
                std::mem::swap(own, first);
            }
            self.flow.current = Some(c);
        }
        self.flow.out.push(b);
    }

    /// A paragraph picture, or a small one inside a line.
    fn picture(&mut self, id: NodeId, s: &ComputedValues, parent: &ComputedValues, cx: &Ctx) {
        let el = self.doc.element(id).unwrap();
        let src = el.attr("src").or_else(|| el.attr("href")).unwrap_or("").to_owned();
        let px = |name| {
            el.attr(name)
                .and_then(|w| w.trim().trim_end_matches("px").parse::<f32>().ok())
                .filter(|_| &*el.name == "img")
                .map(|w| just(w / ROOT_PX))
        };
        let size = (self.env.size)(&src);
        let mut width = css_width(s).or_else(|| px("width"));
        if let Some((w, h)) = size {
            let height = match s.slow_clone_height() {
                GenericSize::LengthPercentage(h) => Some(split(&h.0)),
                _ => px("height"),
            };
            let height = height.filter(|h| h.rem > 0.0 && h.pct == 0.0).map(|h| h.rem);
            if let (None, Some(height)) = (width, height) {
                width = Some(just(height * w as f32 / h.max(1) as f32));
            }
            let own = width.map_or(w as f32 / ROOT_PX, |w| w.rem);
            let tall = own * h as f32 / w.max(1) as f32;
            let is_icon = width.is_none_or(|w| w.pct == 0.0) && tall <= 4.0;
            let has_text = || {
                let holder = self.doc.nodes[id].parent.unwrap_or(id);
                !self.doc.text_content(holder).trim().is_empty()
            };
            let floats = s.slow_clone_float() != Float::None;
            if is_icon && !floats && has_text() {
                let mut run = self.make_run("", parent, cx);
                (run.image, run.image_width, run.image_height) = (Some(src), own, tall);
                self.push_run(run, parent, cx);
                return;
            }
        } else if let Some(alt) = el.attr("alt").map(str::trim).filter(|a| !a.is_empty()) {
            // A picture that cannot be shown leaves its description.
            let alt = format!("[{alt}]");
            self.push_text(&alt, parent, cx);
            return;
        }
        let (image_width, image_height) = size.unwrap_or_default();
        if s.slow_clone_float() != Float::None {
            let blocks = self.nested(|f| {
                let mut b = f.new_block(BlockKind::Image, parent, &Ctx::default());
                b.image = Some(src);
                (b.image_width, b.image_height) = (image_width, image_height);
                b.image_css_width = width.map(|_| Len { rem: 0.0, pct: 1.0 });
                f.flow.out.push(b);
            });
            let mut cell = self.plain_cell(blocks);
            cell.width = width;
            self.float(cell, false, s, cx);
            return;
        }
        self.flush();
        self.anchor(id);
        let mut b = self.new_block(BlockKind::Image, parent, cx);
        b.image = Some(src);
        (b.image_width, b.image_height) = (image_width, image_height);
        b.image_css_width = width;
        self.flow.out.push(b);
    }

    fn plain_cell(&self, blocks: Vec<Block>) -> Cell {
        Cell {
            blocks,
            style: None,
            pad_top: 0.0,
            pad_right: 0.0,
            pad_bottom: 0.0,
            pad_left: 0.0,
            width: None,
            valign: VAlign::Top,
            column: 0,
            colspan: 1,
            rowspan: 1,
        }
    }

    fn children(&mut self, id: NodeId, s: &ComputedValues, cx: &Ctx) {
        for &child in &self.doc.nodes[id].children {
            match &self.doc.nodes[child].kind {
                NodeKind::Text(t) => self.text(t, s, cx),
                NodeKind::Element(_) => self.element(child, s, cx),
                NodeKind::Document => {}
            }
        }
    }

    fn element(&mut self, id: NodeId, parent: &ComputedValues, cx: &Ctx) {
        let Some(s) = computed(self.doc, id) else { return };
        let display = s.slow_clone_display();
        if display.is_none() {
            return;
        }
        if self.is_fixed {
            use style::values::specified::box_::PositionProperty::{Absolute, Fixed};
            if matches!(s.slow_clone_position(), Absolute | Fixed) {
                return;
            }
        }
        let el = self.doc.element(id).unwrap();
        match &*el.name {
            "br" => {
                if let Some(b) = &mut self.flow.current {
                    trim_trailing_space(b);
                }
                self.push_text("\n", parent, cx);
                return;
            }
            // `image` is both SVG's and FB2's tag, always with a prefixed href.
            "img" | "image" => {
                self.picture(id, &s, parent, cx);
                return;
            }
            _ => {}
        }
        if s.slow_clone_float() != Float::None && &*el.name != "table" {
            let text = self.doc.text_content(id);
            let size = |s: &ComputedValues| s.slow_clone_font_size().computed_size().px();
            let is_initial = (1..=3).contains(&text.trim().chars().count())
                && size(&s) >= size(parent) * 1.5;
            self.first_letter = None;
            let cell = self.cell(id, &s, cx);
            self.float(cell, is_initial, &s, cx);
            return;
        }
        let inline = display.is_contents()
            || (display.outside() == DisplayOutside::Inline
                && display.inside() != DisplayInside::Table);
        if !inline {
            self.block(id, cx);
            return;
        }

        self.anchor(id);
        let mut inner = cx.clone();
        if &*el.name == "a" {
            inner.href = el.attr("href").map(str::to_owned).or(inner.href);
            // `epub:type` in EPUB, `type` in FB2.
            inner.is_noteref = el.attr("type").is_some_and(|t| t.contains("noteref") || t == "note")
                || el.attr("role") == Some("doc-noteref");
        }
        // These do not inherit in CSS but do propagate to inline descendants.
        let parent_size = rem(parent.slow_clone_font_size().computed_size());
        inner.shift += match s.slow_clone_baseline_shift() {
            BaselineShift::Keyword(BaselineShiftKeyword::Super) => parent_size / 3.0,
            BaselineShift::Keyword(BaselineShiftKeyword::Sub) => -parent_size / 5.0,
            BaselineShift::Keyword(_) => 0.0,
            BaselineShift::Length(l) => rem(l.resolve(Length::new(parent_size * ROOT_PX * 1.5))),
        };
        let line = s.slow_clone_text_decoration_line();
        inner.underline |= line.contains(TextDecorationLine::UNDERLINE);
        inner.strike |= line.contains(TextDecorationLine::LINE_THROUGH);
        let bg = s.slow_clone_background_color().resolve_to_absolute(&s.slow_clone_color());
        if !bg.is_transparent() {
            inner.background = Some(argb(&bg));
        }
        self.generated(id, Pseudo::Before, &inner);
        self.children(id, &s, &inner);
        self.generated(id, Pseudo::After, &inner);
    }

    fn text(&mut self, raw: &str, s: &ComputedValues, cx: &Ctx) {
        use style::computed_values::white_space_collapse::T as Collapse;
        if s.slow_clone_white_space_collapse() == Collapse::Preserve {
            self.push_text(raw, s, cx);
            return;
        }
        let mut out = String::with_capacity(raw.len());
        let mut space = match &self.flow.current {
            Some(b) => {
                b.runs.last().is_none_or(|r| r.image.is_none() && r.text.ends_with([' ', '\n']))
            }
            None => true,
        };
        for c in raw.chars() {
            if matches!(c, ' ' | '\t' | '\n' | '\r') {
                if !space {
                    out.push(' ');
                }
                space = true;
            } else {
                out.push(c);
                space = false;
            }
        }
        self.push_text(&out, s, cx);
    }

    fn push_text(&mut self, text: &str, s: &ComputedValues, cx: &Ctx) {
        if text.is_empty() {
            return;
        }
        if let Some(letter) = self.first_letter.take() {
            let (first, rest) = text.split_at(initial_len(text));
            let size = |s: &ComputedValues| s.slow_clone_font_size().computed_size().px();
            let is_big = size(&letter) >= size(s) * 1.8;
            if first.is_empty() {
                // Only a space so far.
                self.first_letter = Some(letter).filter(|_| text.trim().is_empty());
            } else if is_big || letter.slow_clone_float() != Float::None && size(&letter) > size(s) {
                let blocks = self.nested(|f| f.push_text(first, &letter, &Ctx::default()));
                let cell = self.plain_cell(blocks);
                self.float(cell, true, &letter, cx);
                return self.push_text(rest, s, cx);
            } else {
                let run = self.make_run(first, &letter, cx);
                self.push_run(run, s, cx);
                return self.push_text(rest, s, cx);
            }
        }
        let run = self.make_run(text, s, cx);
        self.push_run(run, s, cx);
    }

    fn push_run(&mut self, mut run: Run, s: &ComputedValues, cx: &Ctx) {
        if self.flow.current.is_none() {
            let b = self.new_block(BlockKind::Text, s, cx);
            self.flow.current = Some(b);
        }
        let runs = &mut self.flow.current.as_mut().unwrap().runs;
        // Books rarely say that a link is a footnote. It is taken for one when it is a
        // number or a sign after some text; at the start of a line it leads back.
        if run.href.is_some() {
            let short = run.text.trim();
            let is_sign = !short.is_empty()
                && short.chars().count() <= 6
                && !short.chars().any(char::is_alphabetic);
            run.note = cx.is_noteref || is_sign && runs.iter().any(|r| r.text.contains(char::is_alphabetic));
        }
        if let Some(last) = runs.last_mut().filter(|l| l.image.is_none() && run.image.is_none()) {
            let same = Run { text: String::new(), ..last.clone() }
                == Run { text: String::new(), ..run.clone() };
            if same {
                last.text.push_str(&run.text);
                return;
            }
        }
        runs.push(run);
    }

    fn make_run(&self, text: &str, s: &ComputedValues, cx: &Ctx) -> Run {
    let text = match s.slow_clone_text_transform().case() {
        TextTransformCase::Uppercase => text.to_uppercase(),
        TextTransformCase::Lowercase => text.to_lowercase(),
        TextTransformCase::Capitalize => {
            let mut start = true;
            text.chars()
                .flat_map(|c| {
                    let up = start && c.is_alphabetic();
                    start = c.is_whitespace();
                    if up { c.to_uppercase().collect::<Vec<_>>() } else { vec![c] }
                })
                .collect()
        }
        _ => text.to_owned(),
    };
    let (mut family, mut family_name) = (Family::Serif, None);
    for f in s.slow_clone_font_family().families.iter() {
        match f {
            SingleFontFamily::FamilyName(n) => {
                let name = n.name.to_string().to_lowercase();
                if family_name.is_none() && self.env.fonts.contains(&name) {
                    family_name = Some(name);
                }
            }
            SingleFontFamily::Generic(g) => {
                family = match g {
                    GenericFontFamily::SansSerif | GenericFontFamily::SystemUi => Family::Sans,
                    GenericFontFamily::Monospace => Family::Mono,
                    _ => Family::Serif,
                };
                break;
            }
        }
    }
    Run {
        text,
        size: rem(s.slow_clone_font_size().computed_size()),
        weight: s.slow_clone_font_weight().value() as u16,
        italic: s.slow_clone_font_style() != FontStyle::NORMAL,
        family,
        family_name,
        color: own_color(&s.slow_clone_color()),
        background: cx.background,
        underline: cx.underline,
        strike: cx.strike,
        small_caps: s.slow_clone_font_variant_caps()
            != style::values::computed::font::FontVariantCaps::Normal,
        letter_spacing: rem(s.slow_clone_letter_spacing().0.resolve(Length::new(0.0))),
        shift: cx.shift,
        href: cx.href.clone(),
        note: false,
        image: None,
        image_width: 0.0,
        image_height: 0.0,
    }
}

    fn anchor(&mut self, id: NodeId) {
        if let Some(a) = self.doc.element(id).and_then(|e| e.attr("id")) {
            match &mut self.flow.current {
                Some(b) => b.anchors.push(a.to_owned()),
                None => self.flow.anchors.push(a.to_owned()),
            }
        }
    }

    fn list_marker(&self, id: NodeId, s: &ComputedValues) -> String {
        use style::counter_style::CounterStyle;
        let style = match s.slow_clone_list_style_type().0 {
            CounterStyle::Name(n) => n.0.to_string(),
            CounterStyle::None => return String::new(),
            _ => "disc".into(),
        };
        let node = &self.doc.nodes[id];
        let number = |id: NodeId, name: &str| {
            self.doc.element(id)?.attr(name)?.trim().parse::<usize>().ok().filter(|&n| n > 0)
        };
        let mut n = node.parent.and_then(|p| number(p, "start")).unwrap_or(1);
        for &c in node.parent.iter().flat_map(|&p| &self.doc.nodes[p].children) {
            if self.doc.name(c) == "li" {
                n = number(c, "value").unwrap_or(n);
                if c == id {
                    break;
                }
                n += 1;
            }
        }
        let letter = |base: u8| ((base + ((n - 1) % 26) as u8) as char).to_string();
        match style.as_str() {
            "circle" => "◦".into(),
            "square" => "▪".into(),
            "decimal" | "decimal-leading-zero" => format!("{n}."),
            "lower-alpha" | "lower-latin" => format!("{}.", letter(b'a')),
            "upper-alpha" | "upper-latin" => format!("{}.", letter(b'A')),
            "lower-roman" => format!("{}.", roman(n).to_lowercase()),
            "upper-roman" => format!("{}.", roman(n)),
            _ => "•".into(),
        }
    }
}

fn trim_trailing_space(b: &mut Block) {
    if let Some(last) = b.runs.last_mut() {
        if last.text.ends_with(' ') {
            last.text.pop();
        }
    }
}

fn roman(mut n: usize) -> String {
    const T: [(usize, &str); 13] = [
        (1000, "M"), (900, "CM"), (500, "D"), (400, "CD"), (100, "C"), (90, "XC"), (50, "L"),
        (40, "XL"), (10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I"),
    ];
    let mut out = String::new();
    for (v, s) in T {
        while n >= v {
            out.push_str(s);
            n -= v;
        }
    }
    out
}


fn vertical_align(s: &ComputedValues) -> VAlign {
    use style::values::computed::AlignmentBaseline;
    match s.slow_clone_baseline_shift() {
        BaselineShift::Keyword(BaselineShiftKeyword::Top) => VAlign::Top,
        BaselineShift::Keyword(BaselineShiftKeyword::Bottom) => VAlign::Bottom,
        _ if s.slow_clone_alignment_baseline() == AlignmentBaseline::Middle => VAlign::Middle,
        _ => VAlign::Top,
    }
}
