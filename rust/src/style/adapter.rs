//! Stylo's DOM traits for [`Document`]. The tree is static and is styled once, on
//! one thread, so everything about invalidation, animation and shadow DOM is a stub.

use std::ptr::NonNull;

use selectors::attr::{AttrSelectorOperation, CaseSensitivity, NamespaceConstraint};
use selectors::bloom::{BloomFilter, BLOOM_HASH_MASK};
use selectors::matching::{ElementSelectorFlags, MatchingContext};
use selectors::sink::Push;
use selectors::OpaqueElement;
use style::applicable_declarations::ApplicableDeclarationBlock;
use style::bloom::each_relevant_element_hash;
use style::context::{QuirksMode, SharedStyleContext, StyleContext};
use style::data::{ElementDataMut, ElementDataRef, ElementDataWrapper};
use style::dom::{LayoutIterator, NodeInfo, OpaqueNode, TDocument, TElement, TNode, TShadowRoot};
use style::properties::PropertyDeclarationBlock;
use style::selector_parser::{AttrValue, Lang, NonTSPseudoClass, PseudoElement, SelectorImpl};
use style::servo_arc::{Arc, ArcBorrow};
use style::shared_lock::{Locked, SharedRwLock};
use style::traversal::{recalc_style_at, DomTraversal};
use style::values::{AtomIdent, AtomString, GenericAtomIdent};
use style::CaseSensitivityExt;
use style_dom::ElementState;
use web_atoms::{LocalName, LocalNameStaticSet, Namespace, NamespaceStaticSet};

use super::dom::{Document, Element, Node, NodeId, NodeKind};

/// One machine word, because Stylo's style sharing cache relies on that size.
#[derive(Clone, Copy)]
pub struct Handle<'a>(&'a Node);

impl<'a> Handle<'a> {
    /// `doc` must have been linked with [`Document::link`] and not moved since.
    pub(super) fn new(doc: &'a Document, id: NodeId) -> Self {
        Handle(&doc.nodes[id])
    }
    fn doc(&self) -> &'a Document {
        // SAFETY: set by `Document::link` right before the traversal, during which
        // the document stays borrowed.
        unsafe { &*self.0.doc.get() }
    }
    fn at(&self, id: NodeId) -> Self {
        Handle(&self.doc().nodes[id])
    }
    fn el(&self) -> &'a Element {
        self.doc().element(self.0.id).expect("not an element")
    }
    fn siblings(&self) -> &'a [NodeId] {
        self.doc().nodes[self.0.id]
            .parent
            .map_or(&[], |p| &self.doc().nodes[p].children)
    }
    fn is_el(&self) -> bool {
        self.doc().element(self.0.id).is_some()
    }
}

impl PartialEq for Handle<'_> {
    fn eq(&self, o: &Self) -> bool {
        self.0.id == o.0.id
    }
}
impl Eq for Handle<'_> {}
impl std::hash::Hash for Handle<'_> {
    fn hash<H: std::hash::Hasher>(&self, s: &mut H) {
        self.0.id.hash(s)
    }
}
impl std::fmt::Debug for Handle<'_> {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "<{} #{}>", self.doc().name(self.0.id), self.0.id)
    }
}

impl NodeInfo for Handle<'_> {
    fn is_element(&self) -> bool {
        self.is_el()
    }
    fn is_text_node(&self) -> bool {
        matches!(self.doc().nodes[self.0.id].kind, NodeKind::Text(_))
    }
}

impl<'a> TDocument for Handle<'a> {
    type ConcreteNode = Handle<'a>;
    fn as_node(&self) -> Self {
        *self
    }
    fn is_html_document(&self) -> bool {
        true
    }
    fn quirks_mode(&self) -> QuirksMode {
        QuirksMode::NoQuirks
    }
    fn shared_lock(&self) -> &SharedRwLock {
        &self.doc().lock
    }
}

impl<'a> TShadowRoot for Handle<'a> {
    type ConcreteNode = Handle<'a>;
    fn as_node(&self) -> Self {
        *self
    }
    fn host(&self) -> Self {
        unreachable!("no shadow DOM in books")
    }
    fn style_data<'b>(&self) -> Option<&'b style::stylist::CascadeData>
    where
        Self: 'b,
    {
        None
    }
}

impl<'a> TNode for Handle<'a> {
    type ConcreteElement = Handle<'a>;
    type ConcreteDocument = Handle<'a>;
    type ConcreteShadowRoot = Handle<'a>;

    fn parent_node(&self) -> Option<Self> {
        self.doc().nodes[self.0.id].parent.map(|p| self.at(p))
    }
    fn first_child(&self) -> Option<Self> {
        self.doc().nodes[self.0.id].children.first().map(|&c| self.at(c))
    }
    fn last_child(&self) -> Option<Self> {
        self.doc().nodes[self.0.id].children.last().map(|&c| self.at(c))
    }
    fn prev_sibling(&self) -> Option<Self> {
        let i = self.doc().nodes[self.0.id].index.checked_sub(1)?;
        self.siblings().get(i).map(|&c| self.at(c))
    }
    fn next_sibling(&self) -> Option<Self> {
        let i = self.doc().nodes[self.0.id].index + 1;
        self.siblings().get(i).map(|&c| self.at(c))
    }
    fn owner_doc(&self) -> Self {
        self.at(0)
    }
    fn is_in_document(&self) -> bool {
        true
    }
    fn traversal_parent(&self) -> Option<Self> {
        self.parent_node().filter(Handle::is_el)
    }
    fn opaque(&self) -> OpaqueNode {
        OpaqueNode(self.0.id + 1)
    }
    fn debug_id(self) -> usize {
        self.0.id
    }
    fn as_element(&self) -> Option<Self> {
        self.is_el().then_some(*self)
    }
    fn as_document(&self) -> Option<Self> {
        (self.0.id == 0).then_some(*self)
    }
    fn as_shadow_root(&self) -> Option<Self> {
        None
    }
}

impl selectors::Element for Handle<'_> {
    type Impl = SelectorImpl;

    fn opaque(&self) -> OpaqueElement {
        OpaqueElement::from_ptr(NonNull::new((self.0.id + 1) as *mut ()).unwrap())
    }
    fn parent_element(&self) -> Option<Self> {
        TNode::traversal_parent(self)
    }
    fn parent_node_is_shadow_root(&self) -> bool {
        false
    }
    fn containing_shadow_host(&self) -> Option<Self> {
        None
    }
    fn is_pseudo_element(&self) -> bool {
        false
    }
    fn prev_sibling_element(&self) -> Option<Self> {
        let i = self.doc().nodes[self.0.id].index;
        self.siblings()[..i].iter().rev().map(|&c| self.at(c)).find(Handle::is_el)
    }
    fn next_sibling_element(&self) -> Option<Self> {
        let i = self.doc().nodes[self.0.id].index;
        self.siblings()[i + 1..].iter().map(|&c| self.at(c)).find(Handle::is_el)
    }
    fn first_element_child(&self) -> Option<Self> {
        self.doc().nodes[self.0.id].children.iter().map(|&c| self.at(c)).find(Handle::is_el)
    }
    fn is_html_element_in_html_document(&self) -> bool {
        true
    }
    fn has_local_name(&self, name: &LocalName) -> bool {
        self.el().name == *name
    }
    fn has_namespace(&self, ns: &Namespace) -> bool {
        self.el().ns == *ns
    }
    fn is_same_type(&self, other: &Self) -> bool {
        self.el().name == other.el().name
    }
    fn attr_matches(
        &self,
        _ns: &NamespaceConstraint<&GenericAtomIdent<NamespaceStaticSet>>,
        name: &GenericAtomIdent<LocalNameStaticSet>,
        op: &AttrSelectorOperation<&AtomString>,
    ) -> bool {
        self.el().attrs.iter().any(|(n, v)| *n == name.0 && op.eval_str(v))
    }
    fn match_non_ts_pseudo_class(
        &self,
        pc: &NonTSPseudoClass,
        _ctx: &mut MatchingContext<SelectorImpl>,
    ) -> bool {
        match pc {
            NonTSPseudoClass::AnyLink | NonTSPseudoClass::Link => self.is_link(),
            NonTSPseudoClass::Lang(lang) => self.match_element_lang(None, lang),
            _ => false,
        }
    }
    fn match_pseudo_element(&self, _: &PseudoElement, _: &mut MatchingContext<SelectorImpl>) -> bool {
        false
    }
    fn apply_selector_flags(&self, flags: ElementSelectorFlags) {
        let own = flags.for_self();
        if !own.is_empty() {
            let f = &self.el().flags;
            f.set(f.get() | own);
        }
        let parent = flags.for_parent();
        if !parent.is_empty() {
            if let Some(p) = TNode::traversal_parent(self) {
                let f = &p.el().flags;
                f.set(f.get() | parent);
            }
        }
    }
    fn is_link(&self) -> bool {
        &*self.el().name == "a" && self.el().attr("href").is_some()
    }
    fn is_html_slot_element(&self) -> bool {
        false
    }
    fn has_id(&self, id: &AtomIdent, cs: CaseSensitivity) -> bool {
        self.el().id.as_ref().is_some_and(|i| cs.eq_atom(i, id))
    }
    fn has_class(&self, name: &AtomIdent, cs: CaseSensitivity) -> bool {
        self.el().classes.iter().any(|c| cs.eq_atom(c, name))
    }
    fn imported_part(&self, _: &AtomIdent) -> Option<AtomIdent> {
        None
    }
    fn is_part(&self, _: &AtomIdent) -> bool {
        false
    }
    fn is_empty(&self) -> bool {
        self.doc().nodes[self.0.id].children.iter().all(|&c| match &self.doc().nodes[c].kind {
            NodeKind::Text(t) => t.is_empty(),
            _ => false,
        })
    }
    fn is_root(&self) -> bool {
        self.doc().nodes[self.0.id].parent == Some(0)
    }
    fn has_custom_state(&self, _: &AtomIdent) -> bool {
        false
    }
    fn add_element_unique_hashes(&self, filter: &mut BloomFilter) -> bool {
        each_relevant_element_hash(*self, |h| filter.insert_hash(h & BLOOM_HASH_MASK));
        true
    }
}

pub struct Children<'a> {
    parent: Handle<'a>,
    next: usize,
}

impl<'a> Iterator for Children<'a> {
    type Item = Handle<'a>;
    fn next(&mut self) -> Option<Handle<'a>> {
        let id = *self.parent.doc().nodes[self.parent.0.id].children.get(self.next)?;
        self.next += 1;
        Some(self.parent.at(id))
    }
}

impl<'a> TElement for Handle<'a> {
    type ConcreteNode = Handle<'a>;
    type TraversalChildrenIterator = Children<'a>;

    fn as_node(&self) -> Self {
        *self
    }
    fn traversal_children(&self) -> LayoutIterator<Children<'a>> {
        LayoutIterator(Children { parent: *self, next: 0 })
    }
    fn is_html_element(&self) -> bool {
        true
    }
    fn is_mathml_element(&self) -> bool {
        false
    }
    fn is_svg_element(&self) -> bool {
        false
    }
    fn style_attribute(&self) -> Option<ArcBorrow<'_, Locked<PropertyDeclarationBlock>>> {
        self.el().style_attr.as_ref().map(|s| s.borrow_arc())
    }
    fn animation_rule(&self, _: &SharedStyleContext) -> Option<Arc<Locked<PropertyDeclarationBlock>>> {
        None
    }
    fn transition_rule(&self, _: &SharedStyleContext) -> Option<Arc<Locked<PropertyDeclarationBlock>>> {
        None
    }
    fn state(&self) -> ElementState {
        ElementState::empty()
    }
    fn has_part_attr(&self) -> bool {
        false
    }
    fn exports_any_part(&self) -> bool {
        false
    }
    fn id(&self) -> Option<&style::Atom> {
        self.el().id.as_ref()
    }
    fn each_class<F: FnMut(&AtomIdent)>(&self, mut f: F) {
        self.el().classes.iter().for_each(|c| f(AtomIdent::cast(c)));
    }
    fn each_custom_state<F: FnMut(&AtomIdent)>(&self, _: F) {}
    fn each_attr_name<F: FnMut(&style::LocalName)>(&self, mut f: F) {
        self.el().attrs.iter().for_each(|(n, _)| f(GenericAtomIdent::cast(n)));
    }
    fn has_dirty_descendants(&self) -> bool {
        self.el().dirty.get()
    }
    fn has_snapshot(&self) -> bool {
        false
    }
    fn handled_snapshot(&self) -> bool {
        true
    }
    unsafe fn set_handled_snapshot(&self) {}
    unsafe fn set_dirty_descendants(&self) {
        self.el().dirty.set(true)
    }
    unsafe fn unset_dirty_descendants(&self) {
        self.el().dirty.set(false)
    }
    fn store_children_to_process(&self, _: isize) {
        unreachable!("no postorder traversal")
    }
    fn did_process_child(&self) -> isize {
        unreachable!("no postorder traversal")
    }
    unsafe fn ensure_data(&self) -> ElementDataMut<'_> {
        // SAFETY: the traversal is sequential and visits each element once.
        unsafe { &mut *self.el().data.get() }
            .get_or_insert_with(ElementDataWrapper::default)
            .borrow_mut()
    }
    unsafe fn clear_data(&self) {
        unsafe { *self.el().data.get() = None }
    }
    fn has_data(&self) -> bool {
        unsafe { &*self.el().data.get() }.is_some()
    }
    fn borrow_data(&self) -> Option<ElementDataRef<'_>> {
        unsafe { &*self.el().data.get() }.as_ref().map(|d| d.borrow())
    }
    fn mutate_data(&self) -> Option<ElementDataMut<'_>> {
        unsafe { &*self.el().data.get() }.as_ref().map(|d| d.borrow_mut())
    }
    fn skip_item_display_fixup(&self) -> bool {
        false
    }
    fn may_have_animations(&self) -> bool {
        false
    }
    fn set_may_have_animations(&self) {}
    fn has_animations(&self, _: &SharedStyleContext) -> bool {
        false
    }
    fn has_css_animations(&self, _: &SharedStyleContext, _: Option<PseudoElement>) -> bool {
        false
    }
    fn has_css_transitions(&self, _: &SharedStyleContext, _: Option<PseudoElement>) -> bool {
        false
    }
    fn shadow_root(&self) -> Option<Self> {
        None
    }
    fn containing_shadow(&self) -> Option<Self> {
        None
    }
    fn lang_attr(&self) -> Option<AttrValue> {
        self.el().attr("lang").map(AttrValue::from)
    }
    fn match_element_lang(&self, over: Option<Option<AttrValue>>, value: &Lang) -> bool {
        let wanted: &str = value;
        let mut found = over.flatten().map(|v| v.to_string());
        let mut node = Some(*self);
        while let (None, Some(n)) = (&found, node) {
            found = n.el().attr("lang").map(str::to_owned);
            node = TNode::traversal_parent(&n);
        }
        found.is_some_and(|l| {
            let l = l.to_ascii_lowercase();
            let w = wanted.to_ascii_lowercase();
            l == w || l.starts_with(&format!("{w}-"))
        })
    }
    fn is_html_document_body_element(&self) -> bool {
        &*self.el().name == "body"
    }
    fn synthesize_presentational_hints_for_legacy_attributes<'h, V>(&self, _: &mut V)
    where
        V: Push<ApplicableDeclarationBlock<'h>>,
        Self: 'h,
    {
    }
    fn local_name(&self) -> &LocalName {
        &self.el().name
    }
    fn namespace(&self) -> &Namespace {
        &self.el().ns
    }
    fn query_container_size(
        &self,
        _: &style::values::specified::Display,
    ) -> euclid::default::Size2D<Option<app_units::Au>> {
        Default::default()
    }
    fn has_selector_flags(&self, flags: ElementSelectorFlags) -> bool {
        self.el().flags.get().contains(flags)
    }
    fn relative_selector_search_direction(&self) -> ElementSelectorFlags {
        ElementSelectorFlags::empty()
    }
    fn get_attr(&self, attr: &style::LocalName, _: &style::Namespace) -> Option<String> {
        self.el().attrs.iter().find(|(n, _)| *n == attr.0).map(|(_, v)| v.clone())
    }
}

pub struct Recalc<'a>(pub SharedStyleContext<'a>);

impl<'dom> DomTraversal<Handle<'dom>> for Recalc<'_> {
    fn process_preorder<F: FnMut(Handle<'dom>)>(
        &self,
        ctx: &mut StyleContext<Handle<'dom>>,
        node: Handle<'dom>,
        note_child: F,
    ) {
        if let Some(el) = node.as_element() {
            let mut data = unsafe { el.ensure_data() };
            recalc_style_at(self, ctx, el, &mut data, note_child);
            unsafe { el.unset_dirty_descendants() };
        }
    }
    fn needs_postorder_traversal() -> bool {
        false
    }
    fn process_postorder(&self, _: &mut StyleContext<Handle<'dom>>, _: Handle<'dom>) {}
    fn shared_context(&self) -> &SharedStyleContext<'_> {
        &self.0
    }
}
