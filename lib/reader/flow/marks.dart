part of '../flow_reader.dart';

/// Bookmarks and notes of the user.
mixin _Marking on _FlowBase, _Sheets, _Counting, _Loading, _Selecting {
  @override
  Mark bookmarkHere() {
    var quote = '';
    if (layout case final l?) {
      final (from, to) = (l.spotOf(place.offset), l.spotOf(place.offset + 200, isEnd: true));
      quote = l.textBetween(from, to).replaceAll(RegExp(r'\s+'), ' ').trim();
    }
    return Mark(
      id: 0,
      kind: MarkKind.bookmark,
      chapter: chapter,
      offset: place.offset,
      end: place.offset,
      x: 0,
      y: 0,
      quote: quote,
      body: '',
    );
  }

  @override
  bool isOnScreen(Mark mark) {
    final l = layout;
    if (l == null || mark.chapter != chapter) return false;
    if (isScroll) {
      return mark.offset >= place.offset && mark.offset <= l.offsetAt(_view.height - _part!.top);
    }
    final after = sheet.last + 1;
    return mark.offset >= l.pages[sheet.first].start &&
        (after >= l.pages.length || mark.offset < l.pages[after].start);
  }

  @override
  int? pageOfMark(Mark mark) {
    final pages = _pages;
    if (pages.isEmpty || mark.chapter != chapter || layout == null || isScroll) return null;
    return pages.take(chapter).fold(0, (a, b) => a + b) + layout!.pageAt(mark.offset);
  }

  @override
  void goToMark(Mark mark) => unawaited(_jumpTo(mark.chapter, (_) => mark.offset));

  /// The boxes of a range of a chapter on one page.
  List<Rect> _boxes(FlowPart part, int page, int from, int to) {
    final l = part.layout!;
    return l.pages[page].boxesBetween(l.spotOf(from), l.spotOf(to, isEnd: true));
  }

  @override
  Offset? bubbleOf(Mark note) {
    Offset? at;
    for (final (:part, :page, at: origin) in shown) {
      if (part.index != note.chapter) continue;
      final boxes = _boxes(part, page, note.offset, note.end);
      if (boxes.isNotEmpty) at = origin + boxes.last.topRight;
    }
    // Far down a long page.
    if (at != null && (at.dy < 0 || at.dy > _view.height)) return null;
    return at;
  }

  @override
  Rect? get selectionArea {
    for (final (:part, :page, :at) in shown) {
      final selected = _selectedIn(part.index);
      if (selected == null) continue;
      final (from, to) = selected;
      final first = part.layout!.pages[page].boxesBetween(from, to).firstOrNull;
      if (first != null) return first.shift(at);
    }
    return null;
  }

  /// The selection in offsets of the chapter it begins in, with its words.
  ({int chapter, int from, int to, String quote})? get _quoted {
    final ends = _selection;
    if (ends == null) return null;
    final (a, b) = ends;
    final l = _parts.where((p) => p.index == a.chapter).firstOrNull?.layout;
    if (l == null) return null;
    final from = l.offsetOf(a.spot);
    final to = a.chapter == b.chapter ? l.offsetOf(b.spot) : l.length;
    if (to <= from) return null;
    return (chapter: a.chapter, from: from, to: to, quote: quoteOf(selectedText));
  }

  @override
  Mark? bookmarkSelection() {
    final s = _quoted;
    if (s == null) return null;
    return Mark(
      id: 0,
      kind: MarkKind.bookmark,
      chapter: s.chapter,
      offset: s.from,
      end: s.to,
      x: 0,
      y: 0,
      quote: s.quote,
      body: '',
    );
  }

  @override
  Mark? takeNote(Offset at, {Offset? from}) {
    final s = _quoted;
    if (s == null) return null;
    clearMark();
    return Mark(
      id: 0,
      kind: MarkKind.note,
      chapter: s.chapter,
      offset: s.from,
      end: s.to,
      x: 0,
      y: 0,
      quote: s.quote,
      body: '',
    );
  }
}
