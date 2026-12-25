//! A minimal read-only XML tree that Stylo can match selectors against.

use std::cell::{Cell, UnsafeCell};

use anyhow::{anyhow, Result};
use quick_xml::escape::resolve_html5_entity;
use quick_xml::events::{BytesStart, Event};
use quick_xml::Reader;
use selectors::matching::ElementSelectorFlags;
use style::data::ElementDataWrapper;
use style::properties::PropertyDeclarationBlock;
use style::servo_arc::Arc;
use style::shared_lock::{Locked, SharedRwLock};
use style::Atom;
use web_atoms::{LocalName, Namespace};

pub const XHTML_NS: &str = "http://www.w3.org/1999/xhtml";

pub type NodeId = usize;

pub struct Element {
    pub name: LocalName,
    pub ns: Namespace,
    /// Attribute names are stored without their prefix, so `xlink:href` is `href`.
    pub attrs: Vec<(LocalName, String)>,
    pub id: Option<Atom>,
    pub classes: Vec<Atom>,
    pub style_attr: Option<Arc<Locked<PropertyDeclarationBlock>>>,
    pub(super) data: UnsafeCell<Option<ElementDataWrapper>>,
    pub(super) flags: Cell<ElementSelectorFlags>,
    pub(super) dirty: Cell<bool>,
}

impl Element {
    pub fn attr(&self, name: &str) -> Option<&str> {
        self.attrs
            .iter()
            .find(|(n, _)| &**n == name)
            .map(|(_, v)| v.as_str())
    }
}

pub enum NodeKind {
    Document,
    Element(Box<Element>),
    Text(String),
}

pub struct Node {
    pub id: NodeId,
    /// Back pointer for Stylo, valid only during a cascade.
    pub(super) doc: Cell<*const Document>,
    pub kind: NodeKind,
    pub parent: Option<NodeId>,
    pub children: Vec<NodeId>,
    /// Position inside the parent's `children`.
    pub index: usize,
}

pub struct Document {
    pub nodes: Vec<Node>,
    pub lock: SharedRwLock,
}

const MAX_DEPTH: usize = 200;
/// Elements, texts and attributes of one document. Each costs far more memory, once
/// styled and laid out, than the few bytes it can take in a file.
const MOST_NODES: usize = 1_000_000;

impl Document {
    /// Parse XHTML or FB2. Unknown entities are kept as text and unbalanced end
    /// tags are tolerated, because real books contain both.
    pub fn parse(xml: &str) -> Result<Self> {
        let mut doc = Document {
            nodes: vec![Node {
                id: 0,
                doc: Cell::new(std::ptr::null()),
                kind: NodeKind::Document,
                parent: None,
                children: vec![],
                index: 0,
            }],
            lock: SharedRwLock::new(),
        };
        let mut reader = Reader::from_str(xml);
        let config = reader.config_mut();
        config.check_end_names = false;
        config.allow_unmatched_ends = true;

        let mut open: Vec<NodeId> = vec![0];
        let mut attributes = 0;
        loop {
            if doc.nodes.len() + attributes > MOST_NODES {
                return Err(anyhow!(crate::format::TOO_LARGE));
            }
            // Broken files can nest without end; what is deeper stays at this level.
            let parent = open[open.len().min(MAX_DEPTH) - 1];
            match reader.read_event() {
                Ok(Event::Start(e)) => {
                    let element = read_element(&e)?;
                    attributes += element.attrs.len() + element.classes.len();
                    let id = doc.push(parent, NodeKind::Element(Box::new(element)));
                    open.push(id);
                }
                Ok(Event::Empty(e)) => {
                    let element = read_element(&e)?;
                    attributes += element.attrs.len() + element.classes.len();
                    doc.push(parent, NodeKind::Element(Box::new(element)));
                }
                Ok(Event::End(_)) => {
                    if open.len() > 1 {
                        open.pop();
                    }
                }
                Ok(Event::Text(t)) => doc.push_text(parent, &t),
                Ok(Event::CData(t)) => doc.push_text(parent, &t),
                Ok(Event::GeneralRef(r)) => {
                    if let Some(c) = r.resolve_char_ref()? {
                        doc.push_text(parent, c.encode_utf8(&mut [0; 4]));
                    } else {
                        let name = r.to_string();
                        match resolve_html5_entity(&name) {
                            Some(s) => doc.push_text(parent, s),
                            None => doc.push_text(parent, &format!("&{name};")),
                        }
                    }
                }
                Ok(Event::Eof) => break,
                Ok(_) => {}
                Err(e) => {
                    return Err(anyhow!("XML error at {}: {e}", reader.error_position()))
                }
            }
        }
        doc.root_element()
            .ok_or_else(|| anyhow!("document has no root element"))?;
        Ok(doc)
    }

    fn push(&mut self, parent: NodeId, kind: NodeKind) -> NodeId {
        let id = self.nodes.len();
        let index = self.nodes[parent].children.len();
        self.nodes.push(Node {
            id,
            doc: Cell::new(std::ptr::null()),
            kind,
            parent: Some(parent),
            children: vec![],
            index,
        });
        self.nodes[parent].children.push(id);
        id
    }

    fn push_text(&mut self, parent: NodeId, text: &str) {
        if parent == 0 {
            return;
        }
        // Merge with a preceding text node, since entities split the text.
        if let Some(&last) = self.nodes[parent].children.last() {
            if let NodeKind::Text(t) = &mut self.nodes[last].kind {
                t.push_str(text);
                return;
            }
        }
        self.push(parent, NodeKind::Text(text.to_owned()));
    }

    /// Point every node at this document. Needed before each cascade.
    pub(super) fn link(&self) {
        self.nodes.iter().for_each(|n| n.doc.set(self));
    }

    pub fn root_element(&self) -> Option<NodeId> {
        self.nodes[0].children.iter().copied().find(|&c| self.element(c).is_some())
    }

    pub fn element(&self, id: NodeId) -> Option<&Element> {
        match &self.nodes[id].kind {
            NodeKind::Element(e) => Some(e),
            _ => None,
        }
    }

    pub fn name(&self, id: NodeId) -> &str {
        self.element(id).map_or("", |e| &*e.name)
    }

    pub fn is_inside(&self, id: NodeId, outer: NodeId) -> bool {
        std::iter::successors(Some(id), |&n| self.nodes[n].parent).any(|n| n == outer)
    }

    pub fn set_attr(&mut self, id: NodeId, name: &str, value: &str) {
        if let NodeKind::Element(e) = &mut self.nodes[id].kind {
            e.attrs.push((LocalName::from(name), value.to_owned()));
        }
    }

    /// All elements with the given local name, in document order.
    pub fn find_all<'a>(&'a self, name: &'a str) -> impl Iterator<Item = NodeId> + 'a {
        (0..self.nodes.len()).filter(move |&i| self.name(i) == name)
    }

    pub fn text_content(&self, id: NodeId) -> String {
        let mut out = String::new();
        self.collect_text(id, &mut out);
        out
    }

    fn collect_text(&self, id: NodeId, out: &mut String) {
        if let NodeKind::Text(t) = &self.nodes[id].kind {
            out.push_str(t);
        }
        for &c in &self.nodes[id].children {
            self.collect_text(c, out);
        }
    }
}

fn read_element(e: &BytesStart) -> Result<Element> {
    let name = e.local_name().as_ref().to_ascii_lowercase();
    let mut attrs = Vec::new();
    let mut id = None;
    let mut classes = Vec::new();
    for a in e.attributes().with_checks(false).flatten() {
        let key = a.key.local_name().as_ref().to_ascii_lowercase();
        let raw = a.value;
        let value = quick_xml::escape::unescape_with(&raw, resolve_html5_entity)
            .map(|v| v.into_owned())
            .unwrap_or_else(|_| raw.into_owned());
        match key.as_str() {
            "id" => id = Some(Atom::from(value.as_str())),
            "class" => classes = value.split_ascii_whitespace().map(Atom::from).collect(),
            _ => {}
        }
        attrs.push((LocalName::from(key), value));
    }
    Ok(Element {
        name: LocalName::from(name),
        ns: Namespace::from(XHTML_NS),
        attrs,
        id,
        classes,
        style_attr: None,
        data: UnsafeCell::new(None),
        flags: Cell::new(ElementSelectorFlags::empty()),
        dirty: Cell::new(true),
    })
}
