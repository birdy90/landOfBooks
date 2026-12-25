//! CSS cascade for book content, built on Stylo.

pub mod adapter;
pub mod dom;

use std::cell::RefCell;
use std::sync::Once;

use cssparser::SourceLocation;
use selectors::matching::QuirksMode;
use style::animation::DocumentAnimationSet;
use style::context::{RegisteredSpeculativePainter, RegisteredSpeculativePainters, SharedStyleContext};
use style::device::servo::{FontMetricsProvider, MediaData};
use style::device::Device;
use style::error_reporting::{ContextualParseError, ParseErrorReporter};
use style::font_metrics::FontMetrics;
use style::global_style_data::GLOBAL_STYLE_DATA;
use style::media_queries::{MediaList, MediaType};
use style::properties::style_structs::Font;
use style::properties::{parse_style_attribute, ComputedValues};
use style::queries::values::{
    PrefersColorScheme, PrefersContrast, PrefersReducedMotion, PrefersReducedTransparency,
};
use style::selector_parser::SnapshotMap;
use style::servo::media_features::PointerCapabilities;
use style::servo_arc::Arc;
use style::shared_lock::StylesheetGuards;
use style::stylesheets::{
    AllowImportRules, CssRuleType, DocumentStyleSheet, Origin, Stylesheet, UrlExtraData,
};
use style::stylist::Stylist;
use style::thread_state::{self, ThreadState};
use style::traversal::DomTraversal;
use style::traversal_flags::TraversalFlags;
use style::values::computed::font::{GenericFontFamily, QueryFontMetricsFlags};
use style::values::computed::{CSSPixelLength, Length};
use style::Atom;

use adapter::{Handle, Recalc};
use dom::{Document, NodeId, NodeKind};

/// Base font size the cascade runs with. Results are divided by it, so sizes come
/// out in "rem" and the reader can apply any font size without a new cascade.
pub const ROOT_PX: f32 = 16.0;

/// Width used for media queries and for the rare vertical margins in percent.
pub const VIEWPORT_W: f32 = 720.0;
const VIEWPORT_H: f32 = 960.0;

const BASE_CSS: &str = include_str!("base.css");

/// Standalone Stylo compiles out `break-*` and `page-break-*`. They are renamed to
/// custom properties that do not inherit, so the cascade still resolves them.
const BREAK_PROPS: &str = "
@property --lob-break-before { syntax: '*'; inherits: false }
@property --lob-break-after { syntax: '*'; inherits: false }
@property --lob-break-inside { syntax: '*'; inherits: false }
";

fn rename_breaks(css: &str) -> String {
    let mut css = css.to_owned();
    for side in ["before", "after", "inside"] {
        let own = format!("--lob-brk-{side}");
        css = css
            .replace(&format!("-webkit-column-break-{side}"), "--lob-ignored")
            .replace(&format!("page-break-{side}"), &own)
            .replace(&format!("break-{side}"), &own)
            .replace(&own, &format!("--lob-break-{side}"));
    }
    css
}

/// Value of `break-before`, `break-after` or `break-inside`; empty when unset.
pub fn break_value(style: &ComputedValues, side: &str) -> String {
    let name = Atom::from(format!("lob-break-{side}"));
    style
        .custom_properties()
        .non_inherited
        .get(&name)
        .map(|v| v.to_variable_value().css.trim().to_ascii_lowercase())
        .unwrap_or_default()
}

#[derive(Debug)]
struct NoFontMetrics;

impl FontMetricsProvider for NoFontMetrics {
    fn query_font_metrics(
        &self,
        _: bool,
        _: &Font,
        _: CSSPixelLength,
        _: QueryFontMetricsFlags,
    ) -> FontMetrics {
        // Stylo falls back to 0.5em for `ex` and `ch`.
        FontMetrics::default()
    }
    fn base_size_for_generic(&self, _: GenericFontFamily) -> Length {
        Length::new(ROOT_PX)
    }
}

struct NoPainters;
impl RegisteredSpeculativePainters for NoPainters {
    fn get(&self, _: &Atom) -> Option<&dyn RegisteredSpeculativePainter> {
        None
    }
}

/// Collects declarations and rules that Stylo rejected.
#[derive(Default)]
pub struct CssErrors(RefCell<Vec<String>>);

impl CssErrors {
    pub fn into_vec(self) -> Vec<String> {
        self.0.into_inner()
    }
}

impl ParseErrorReporter for CssErrors {
    fn report_error(&self, _: &UrlExtraData, _: SourceLocation, e: ContextualParseError) {
        self.0.borrow_mut().push(e.to_string());
    }
}

fn base_url() -> UrlExtraData {
    UrlExtraData::from(url::Url::parse("book:///").unwrap())
}

fn enable_properties() {
    static ONCE: Once = Once::new();
    ONCE.call_once(|| {
        style_config::set_pref!("layout.css.columns.enabled", true);
        style_config::set_pref!("layout.css.counters.enabled", true);
    });
}

fn device() -> Device {
    let viewport = euclid::Size2D::new(VIEWPORT_W, VIEWPORT_H);
    let ratio = euclid::Scale::new(1.0);
    Device::new(
        ComputedValues::initial_values_with_font_override(Font::initial_values()),
        Box::new(NoFontMetrics),
        "".into(),
        (0, 0),
        MediaData {
            media_type: MediaType::screen(),
            viewport_size: viewport,
            device_size: viewport * ratio,
            device_pixel_ratio: ratio,
            quirks_mode: QuirksMode::NoQuirks,
            prefers_color_scheme: PrefersColorScheme::Light,
            prefers_contrast: PrefersContrast::NoPreference,
            prefers_reduced_motion: PrefersReducedMotion::NoPreference,
            prefers_reduced_transparency: PrefersReducedTransparency::NoPreference,
            primary_pointer_capabilities: PointerCapabilities::default(),
            all_pointer_capabilities: PointerCapabilities::default(),
        },
    )
}

/// Run the cascade over the document. `author_css` is in document order. With
/// `book_styles` off only the base sheet applies.
pub fn cascade(
    doc: &mut Document,
    author_css: &[String],
    book_styles: bool,
    errors: Option<&CssErrors>,
) {
    enable_properties();
    let url = base_url();
    let reporter = errors.map(|e| e as &dyn ParseErrorReporter);

    if book_styles {
        for node in &mut doc.nodes {
            if let NodeKind::Element(e) = &mut node.kind {
                if let Some(css) = e.attr("style").map(str::to_owned) {
                    let css = rename_breaks(&css);
                    let block = parse_style_attribute(
                        &css,
                        &url,
                        reporter,
                        QuirksMode::NoQuirks,
                        CssRuleType::Style,
                    );
                    e.style_attr = Some(Arc::new(doc.lock.wrap(block)));
                }
            }
        }
    }

    let doc = &*doc;
    doc.link();
    let mut stylist = Stylist::new(device(), QuirksMode::NoQuirks);
    let mut add = |css: &str, origin, reporter| {
        let sheet = Stylesheet::from_str(
            css,
            url.clone(),
            origin,
            Arc::new(doc.lock.wrap(MediaList::empty())),
            doc.lock.clone(),
            None,
            reporter,
            QuirksMode::NoQuirks,
            AllowImportRules::Yes,
        );
        stylist.append_stylesheet(DocumentStyleSheet(Arc::new(sheet)), &doc.lock.read());
    };
    add(BREAK_PROPS, Origin::UserAgent, None);
    add(&rename_breaks(BASE_CSS), Origin::UserAgent, None);
    if book_styles {
        for css in author_css {
            add(&rename_breaks(css), Origin::Author, reporter);
        }
    }

    thread_state::enter(ThreadState::LAYOUT);
    {
        let guard = doc.lock.read();
        let guards = StylesheetGuards::same(&guard);
        let root = Handle::new(doc, doc.root_element().expect("checked at parse"));
        let snapshots = SnapshotMap::new();
        stylist.flush(&guards).process_style(root, Some(&snapshots));
        let shared = SharedStyleContext {
            traversal_flags: TraversalFlags::empty(),
            stylist: &stylist,
            options: GLOBAL_STYLE_DATA.options.clone(),
            guards,
            visited_styles_enabled: false,
            animations: DocumentAnimationSet::default(),
            current_time_for_animations: 0.0,
            snapshot_map: &snapshots,
            registered_speculative_painters: &NoPainters,
        };
        let token = Recalc::pre_traverse(root, &shared);
        if token.should_traverse() {
            style::driver::traverse_dom(&Recalc(shared), token, None);
        }
    }
    thread_state::exit(ThreadState::LAYOUT);
}

/// Computed style of an element, or `None` inside `display: none`.
pub fn computed(doc: &Document, id: NodeId) -> Option<Arc<ComputedValues>> {
    // SAFETY: the cascade is over, so nothing mutates the data any more.
    let data = unsafe { &*doc.element(id)?.data.get() }.as_ref()?.borrow();
    data.styles.get_primary().cloned()
}

#[derive(Clone, Copy)]
pub enum Pseudo {
    Before,
    After,
    FirstLetter,
}

/// Computed style of a pseudo-element, if the book has rules for it.
pub fn pseudo(doc: &Document, id: NodeId, which: Pseudo) -> Option<Arc<ComputedValues>> {
    use style::selector_parser::PseudoElement;
    // SAFETY: as in `computed`.
    let data = unsafe { &*doc.element(id)?.data.get() }.as_ref()?.borrow();
    let which = match which {
        Pseudo::Before => PseudoElement::Before,
        Pseudo::After => PseudoElement::After,
        Pseudo::FirstLetter => PseudoElement::FirstLetter,
    };
    data.styles.pseudos.get(&which).cloned()
}

/// Property names used by author CSS that Stylo parsed successfully.
pub fn declared_properties(css: &str) -> Vec<String> {
    let mut names = std::collections::BTreeSet::new();
    // Declarations are `name: value` pairs inside innermost braces.
    for body in css.split('{').skip(1) {
        for decl in body.split('}').next().unwrap_or("").split(';') {
            if let Some((name, _)) = decl.split_once(':') {
                let name = name.rsplit("*/").next().unwrap_or(name).trim();
                if !name.is_empty() && name.chars().all(|c| c.is_ascii_alphanumeric() || c == '-') {
                    names.insert(name.to_ascii_lowercase());
                }
            }
        }
    }
    names.into_iter().collect()
}
