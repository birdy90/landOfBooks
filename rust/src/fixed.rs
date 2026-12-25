//! EPUB pages of a fixed size: every positioned element becomes a part with its own place.

use style::properties::ComputedValues;
use style::values::computed::{Length, LengthPercentage};
use style::values::generics::length::GenericSize;
use style::values::generics::position::{GenericInset, GenericZIndex};
use style::values::specified::box_::PositionProperty as Position;

use crate::book::{decoration, flatten_fixed, BoxStyle, Chapter, Env, FontFile};
use crate::style::dom::{Document, NodeId, NodeKind};
use crate::style::computed;

/// Something on a page. All lengths are in CSS pixels.
#[derive(Debug, Clone)]
pub struct FixedPart {
    /// From the part to the page: x' = a·x + c·y + e, y' = b·x + d·y + f.
    pub matrix: Vec<f32>,
    /// `None` is as wide as the text.
    pub width: Option<f32>,
    /// `None` is as tall as the text.
    pub height: Option<f32>,
    /// Without a width the part ends at its place instead of beginning there.
    pub from_right: bool,
    /// The same for the height.
    pub from_bottom: bool,
    pub style: Option<BoxStyle>,
    pub image: Option<String>,
    pub image_width: u32,
    pub image_height: u32,
    pub content: Option<Chapter>,
    /// All of the part leads there.
    pub href: Option<String>,
}

#[derive(Debug, Clone)]
pub struct FixedPage {
    pub width: f32,
    pub height: f32,
    /// From back to front.
    pub parts: Vec<FixedPart>,
    pub fonts: Vec<FontFile>,
}

type Matrix = [f32; 6];

fn then(outer: Matrix, inner: Matrix) -> Matrix {
    let [a, b, c, d, e, f] = outer;
    let [p, q, r, s, t, u] = inner;
    [a * p + c * q, b * p + d * q, a * r + c * s, b * r + d * s, a * t + c * u + e, b * t + d * u + f]
}

fn moved(m: Matrix, x: f32, y: f32) -> Matrix {
    then(m, [1.0, 0.0, 0.0, 1.0, x, y])
}

/// What positions are counted from.
#[derive(Clone, Copy)]
struct Area {
    matrix: Matrix,
    width: f32,
    height: f32,
    z: i32,
}

struct Placer<'a> {
    doc: &'a Document,
    env: &'a Env<'a>,
    parts: Vec<(i32, FixedPart)>,
}

fn px(l: &LengthPercentage, whole: f32) -> f32 {
    l.resolve(Length::new(whole)).px()
}

fn size(s: &GenericSize<style::values::computed::NonNegativeLengthPercentage>, whole: f32) -> Option<f32> {
    match s {
        GenericSize::LengthPercentage(l) => Some(px(&l.0, whole)),
        _ => None,
    }
}

fn numbers(text: &str) -> Vec<f32> {
    text.split([',', ' ', '\n', '\t']).filter_map(|v| v.trim().parse().ok()).collect()
}

/// `1200`, `1200px`; nothing for percentages.
fn attr_px(doc: &Document, id: NodeId, name: &str) -> Option<f32> {
    doc.element(id)?.attr(name)?.trim().trim_end_matches("px").parse().ok()
}

fn is_out_of_flow(s: &ComputedValues) -> bool {
    matches!(s.slow_clone_position(), Position::Absolute | Position::Fixed)
}

/// The size a page asks for: its viewport, or the one of its only drawing.
pub fn page_size(doc: &Document) -> Option<(f32, f32)> {
    for id in doc.find_all("meta") {
        let e = doc.element(id)?;
        if !e.attr("name").is_some_and(|n| n.eq_ignore_ascii_case("viewport")) {
            continue;
        }
        let content = e.attr("content").unwrap_or("");
        let value = |name: &str| {
            content.split([',', ';']).find_map(|p| {
                let (key, value) = p.split_once('=')?;
                (key.trim() == name).then(|| value.trim().trim_end_matches("px").parse::<f32>().ok())?
            })
        };
        if let (Some(w), Some(h)) = (value("width"), value("height")) {
            return Some((w, h)).filter(|s| s.0 > 0.0 && s.1 > 0.0);
        }
    }
    let svg = doc.find_all("svg").next()?;
    let e = doc.element(svg)?;
    let view = e.attr("viewbox").or_else(|| e.attr("viewBox")).map(numbers).unwrap_or_default();
    match view[..] {
        [_, _, w, h] if w > 0.0 && h > 0.0 => Some((w, h)),
        _ => Some((attr_px(doc, svg, "width")?, attr_px(doc, svg, "height")?)),
    }
}

/// Parts of a page after the cascade.
pub fn place(doc: &Document, env: &Env, width: f32, height: f32) -> Vec<FixedPart> {
    let mut p = Placer { doc, env, parts: vec![] };
    let area = Area { matrix: [1.0, 0.0, 0.0, 1.0, 0.0, 0.0], width, height, z: 0 };
    if let Some(body) = doc.find_all("body").next().or_else(|| doc.root_element()) {
        if let Some(s) = computed(doc, body) {
            // The color of the body covers the page.
            if let Some(style) = decoration(&s) {
                p.push(0, area.matrix, Some(width), Some(height), |part| part.style = Some(style));
            }
        }
        p.inside(body, area, true, true);
    }
    // The order of the document decides between equals.
    p.parts.sort_by_key(|p| p.0);
    p.parts.into_iter().map(|p| p.1).collect()
}

impl Placer<'_> {
    fn push(
        &mut self,
        z: i32,
        matrix: Matrix,
        width: Option<f32>,
        height: Option<f32>,
        fill: impl FnOnce(&mut FixedPart),
    ) {
        let mut part = FixedPart {
            matrix: matrix.to_vec(),
            width,
            height,
            from_right: false,
            from_bottom: false,
            style: None,
            image: None,
            image_width: 0,
            image_height: 0,
            content: None,
            href: None,
        };
        fill(&mut part);
        self.parts.push((z, part));
    }

    /// What is in the flow of an element, and then everything placed over it.
    /// `is_drawn`: its background and border are there already.
    fn inside(&mut self, id: NodeId, area: Area, has_width: bool, is_drawn: bool) {
        let mut pictures = vec![];
        let has_text = self.scan(id, &mut pictures);
        if has_text {
            let mut content = flatten_fixed(self.doc, self.env, id, is_drawn);
            if !content.blocks.is_empty() {
                crate::book::each_mut(&mut content.blocks, &mut |b| {
                    b.line_height = b.line_height.or(Some(1.2));
                });
                self.push(area.z, area.matrix, has_width.then_some(area.width), None, |p| {
                    p.content = Some(content);
                });
            }
        } else {
            let mut y = 0.0;
            for picture in pictures {
                y += self.picture(picture, area, y);
            }
        }
        // Places inside are counted from within the border.
        let mut within = area;
        if let Some(s) = computed(self.doc, id).filter(|s| is_out_of_flow(s)) {
            let b = s.get_border();
            let (left, top) = (b.border_left_width.0.to_f32_px(), b.border_top_width.0.to_f32_px());
            within.matrix = moved(area.matrix, left, top);
            within.width -= left + b.border_right_width.0.to_f32_px();
            within.height -= top + b.border_bottom_width.0.to_f32_px();
        }
        self.over(id, within);
    }

    /// Text in the flow of an element, and pictures there.
    fn scan(&self, id: NodeId, pictures: &mut Vec<NodeId>) -> bool {
        let mut has_text = false;
        for &c in &self.doc.nodes[id].children {
            match &self.doc.nodes[c].kind {
                NodeKind::Text(t) => has_text |= !t.trim().is_empty(),
                NodeKind::Element(_) => {
                    let Some(s) = computed(self.doc, c) else { continue };
                    if s.slow_clone_display().is_none() || is_out_of_flow(&s) {
                        continue;
                    }
                    match self.doc.name(c) {
                        "img" | "svg" => pictures.push(c),
                        _ => has_text |= self.scan(c, pictures),
                    }
                }
                NodeKind::Document => {}
            }
        }
        has_text
    }

    /// The link an element is in.
    fn link(&self, id: NodeId) -> Option<String> {
        let mut at = Some(id);
        while let Some(id) = at {
            if self.doc.name(id) == "a" {
                return self.doc.element(id)?.attr("href").map(str::to_owned);
            }
            at = self.doc.nodes[id].parent;
        }
        None
    }

    /// Returns the height it takes.
    fn picture(&mut self, id: NodeId, area: Area, y: f32) -> f32 {
        let Some(s) = computed(self.doc, id) else { return 0.0 };
        let asked_w = size(&s.slow_clone_width(), area.width).or(attr_px(self.doc, id, "width"));
        let asked_h = size(&s.slow_clone_height(), area.height).or(attr_px(self.doc, id, "height"));
        let m = moved(area.matrix, 0.0, y);
        if self.doc.name(id) == "svg" {
            let (w, h) = (asked_w.unwrap_or(area.width), asked_h.unwrap_or(area.height));
            self.drawing(id, Area { matrix: m, width: w, height: h, z: area.z });
            return h;
        }
        let src = self.doc.element(id).and_then(|e| e.attr("src")).unwrap_or("").to_owned();
        let Some((iw, ih)) = (self.env.size)(&src) else { return 0.0 };
        let ratio = ih as f32 / iw.max(1) as f32;
        let w = asked_w.or(asked_h.map(|h| h / ratio.max(1e-6))).unwrap_or(iw as f32);
        let h = asked_h.unwrap_or(w * ratio);
        let href = self.link(id);
        self.push(area.z, m, Some(w), Some(h), |p| {
            p.href = href;
            (p.image, p.image_width, p.image_height) = (Some(src), iw, ih);
        });
        h
    }

    /// Pictures of an SVG, which many comics are made of.
    fn drawing(&mut self, svg: NodeId, area: Area) {
        let e = self.doc.element(svg).unwrap();
        let view = e.attr("viewbox").or_else(|| e.attr("viewBox")).map(numbers).unwrap_or_default();
        let (matrix, vw, vh) = match view[..] {
            [x, y, w, h] if w > 0.0 && h > 0.0 => {
                let free = e.attr("preserveaspectratio").or_else(|| e.attr("preserveAspectRatio"));
                let (sx, sy) = (area.width / w, area.height / h);
                let (sx, sy) = if free == Some("none") { (sx, sy) } else { (sx.min(sy), sx.min(sy)) };
                let (dx, dy) = ((area.width - w * sx) / 2.0, (area.height - h * sy) / 2.0);
                (then(area.matrix, [sx, 0.0, 0.0, sy, dx - x * sx, dy - y * sy]), w, h)
            }
            _ => (area.matrix, area.width, area.height),
        };
        for id in self.doc.find_all("image").filter(|&i| self.doc.is_inside(i, svg)).collect::<Vec<_>>() {
            let el = self.doc.element(id).unwrap();
            let src = el.attr("href").or_else(|| el.attr("src")).unwrap_or("").to_owned();
            let Some((iw, ih)) = (self.env.size)(&src) else { continue };
            let at = |name| attr_px(self.doc, id, name);
            let share = |name: &str, whole: f32| {
                let v = el.attr(name)?.trim().strip_suffix('%')?.parse::<f32>().ok()?;
                Some(whole * v / 100.0)
            };
            let w = at("width").or(share("width", vw)).unwrap_or(iw as f32);
            let h = at("height").or(share("height", vh)).unwrap_or(ih as f32);
            // The picture keeps its proportions inside its box.
            let by = (w / iw.max(1) as f32).min(h / ih.max(1) as f32);
            let (pw, ph) = (iw as f32 * by, ih as f32 * by);
            let x = at("x").unwrap_or(0.0) + (w - pw) / 2.0;
            let y = at("y").unwrap_or(0.0) + (h - ph) / 2.0;
            let href = self.link(id);
            self.push(area.z, moved(matrix, x, y), Some(pw), Some(ph), |p| {
                p.href = href;
                (p.image, p.image_width, p.image_height) = (Some(src), iw, ih);
            });
        }
    }

    /// Elements inside `id` that have places of their own.
    fn over(&mut self, id: NodeId, area: Area) {
        for &c in &self.doc.nodes[id].children {
            if self.doc.element(c).is_none() {
                continue;
            }
            let Some(s) = computed(self.doc, c) else { continue };
            if s.slow_clone_display().is_none() || self.doc.name(c) == "svg" && !is_out_of_flow(&s) {
                continue;
            }
            let p = s.get_position();
            let inset = |i: &GenericInset<_, LengthPercentage>, whole: f32| match i {
                GenericInset::LengthPercentage(l) => Some(px(l, whole)),
                _ => None,
            };
            let (left, right) = (inset(&p.left, area.width), inset(&p.right, area.width));
            let (top, bottom) = (inset(&p.top, area.height), inset(&p.bottom, area.height));
            let (width, height) =
                (size(&s.slow_clone_width(), area.width), size(&s.slow_clone_height(), area.height));
            let z = match s.slow_clone_z_index() {
                GenericZIndex::Integer(z) if area.z == 0 => z,
                _ => area.z,
            };
            if !is_out_of_flow(&s) {
                // A page is often wrapped in elements of its own size.
                let is_moved = s.slow_clone_position() == Position::Relative;
                let shift = |a: Option<f32>, b: Option<f32>| {
                    if is_moved { a.or(b.map(|b| -b)).unwrap_or(0.0) } else { 0.0 }
                };
                let mut inner = area;
                if is_moved {
                    inner.matrix = moved(area.matrix, shift(left, right), shift(top, bottom));
                    inner.width = width.unwrap_or(area.width);
                    inner.height = height.unwrap_or(area.height);
                    inner.z = z;
                }
                inner.matrix = self.turned(&s, inner.matrix, inner.width, inner.height);
                self.over(c, inner);
                continue;
            }
            self.positioned(c, &s, area, (left, top, right, bottom), (width, height), z);
        }
    }

    #[allow(clippy::type_complexity)]
    fn positioned(
        &mut self,
        id: NodeId,
        s: &ComputedValues,
        area: Area,
        (left, top, right, bottom): (Option<f32>, Option<f32>, Option<f32>, Option<f32>),
        (width, height): (Option<f32>, Option<f32>),
        z: i32,
    ) {
        use style::computed_values::text_wrap_mode::T as Wrap;
        let (padding, border) = (s.get_padding(), s.get_border());
        let sides = px(&padding.padding_left.0, area.width)
            + px(&padding.padding_right.0, area.width)
            + border.border_left_width.0.to_f32_px()
            + border.border_right_width.0.to_f32_px();
        let ends = px(&padding.padding_top.0, area.width)
            + px(&padding.padding_bottom.0, area.width)
            + border.border_top_width.0.to_f32_px()
            + border.border_bottom_width.0.to_f32_px();
        let is_picture = matches!(self.doc.name(id), "img" | "svg");
        use style::computed_values::box_sizing::T as Sizing;
        let is_whole = s.slow_clone_box_sizing() == Sizing::BorderBox;
        let (more_w, more_h) = if is_whole { (0.0, 0.0) } else { (sides, ends) };
        let width = width
            .map(|w| w + more_w)
            .or_else(|| Some(area.width - left? - right?).filter(|w| *w > 0.0 && !is_picture));
        let height = height
            .map(|h| h + more_h)
            .or_else(|| Some(area.height - top? - bottom?).filter(|h| *h > 0.0 && !is_picture));
        let from_bottom = top.is_none() && bottom.is_some() && height.is_none();
        let from_right = left.is_none() && right.is_some() && width.is_none();
        let x = match (left, right) {
            (Some(l), _) => l,
            (None, Some(r)) => area.width - r - width.unwrap_or(0.0),
            _ => 0.0,
        };
        let y = match (top, bottom) {
            (Some(t), _) => t,
            (None, Some(b)) => area.height - b - height.unwrap_or(0.0),
            _ => 0.0,
        };
        let own = (width.unwrap_or(area.width - x), height.unwrap_or(0.0));
        let matrix = self.turned(s, moved(area.matrix, x, y), own.0, own.1);
        if is_picture {
            let inner = Area { matrix, width: area.width, height: area.height, z };
            self.picture(id, inner, 0.0);
            return;
        }
        let is_drawn = width.is_some() && height.is_some();
        if let Some(style) = decoration(s).filter(|_| is_drawn) {
            self.push(z, matrix, width, height, |p| p.style = Some(style));
        }
        // Links are often empty boxes over a picture.
        if self.doc.name(id) == "a" && is_drawn {
            let href = self.link(id);
            self.push(z, matrix, width, height, |p| p.href = href);
        }
        let inner = Area { matrix, width: own.0, height: height.unwrap_or(area.height), z };
        let is_one_line = s.slow_clone_text_wrap_mode() == Wrap::Nowrap;
        let before = self.parts.len();
        self.inside(id, inner, width.is_some() && !is_one_line, is_drawn);
        if let Some((_, part)) = self.parts.get_mut(before) {
            part.from_right = from_right && part.width.is_none();
            part.from_bottom = from_bottom && part.height.is_none();
        }
    }

    fn turned(&self, s: &ComputedValues, matrix: Matrix, width: f32, height: f32) -> Matrix {
        let transform = s.slow_clone_transform();
        if transform.0.is_empty() {
            return matrix;
        }
        let whole = euclid::default::Rect::new(
            euclid::default::Point2D::zero(),
            euclid::default::Size2D::new(Length::new(width), Length::new(height)),
        );
        let Ok((m, _)) = transform.to_transform_3d_matrix(Some(&whole.cast_unit())) else { return matrix };
        let origin = s.slow_clone_transform_origin();
        let (ox, oy) = (px(&origin.horizontal, width), px(&origin.vertical, height));
        let m = [m.m11, m.m12, m.m21, m.m22, m.m41, m.m42];
        moved(then(moved(matrix, ox, oy), m), -ox, -oy)
    }
}

