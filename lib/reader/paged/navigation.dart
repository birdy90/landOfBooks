part of '../paged_reader.dart';

/// Turning pages, going to one, links and the contents.
mixin _Turning on _PagedBase, _Geometry, _Strip, _Rendering {
  @override
  int get globalPage => page;
  @override
  int get pageCount => sizes.length;
  @override
  void goToPage(int page) => _jumpTo(page);

  @override
  void _jumpTo(int to) {
    if (to < 0 || to >= sizes.length || (!isScroll && sheet.contains(to))) return;
    final from = (from: place, page: page + 1);
    goTo(to);
    if (place != from.from) remember(from);
  }

  @override
  void backTo(Place to) => goTo(to.chapter, to.offset);

  @override
  @override
  Future<void> rewind() async => goTo(0);

  @override
  void goTo(int page, [int offset = 0]) {
    if (page < 0 || page >= sizes.length || (!isScroll && sheet.contains(page))) return;
    stop();
    moved((chapter: page, offset: offset));
    if (isScroll) _unroll();
    _show();
    notifyListeners();
  }

  /// The table of contents. Read when it is first shown.
  late final Future<List<OutlineItem>> outline = _book.outline().then((o) => _outline = o);
  List<OutlineItem> _outline = const [];

  @override
  late final headings = outline.then(
    (all) => [for (final o in all) (title: o.title, depth: o.depth)],
  );
  @override
  int? headingPage(int index) => _outline[index].page;
  @override
  void goToHeading(int index) {
    if (_outline[index].page case final page?) _jumpTo(page);
  }

  @override
  int get currentHeading {
    var best = -1, bestPage = -1;
    for (final (i, item) in _outline.indexed) {
      final p = item.page;
      if (p != null && p <= sheet.last && p >= bestPage) (best, bestPage) = (i, p);
    }
    return best;
  }

  // Links

  PageLink? _linkAt(Offset at) {
    for (final (page, box) in boxes) {
      if (!box.contains(at)) continue;
      final share = (at - box.topLeft).scale(1 / box.width, 1 / box.height);
      return _links[page]?.where((l) => l.area.contains(share)).lastOrNull;
    }
    return null;
  }

  @override
  void tap(Offset at) {
    final link = _linkAt(at);
    if (link == null) return;
    final page = boxes.firstWhere((b) => b.$2.contains(at)).$1;
    final target = _book.target(page, link.href);
    if (target?.url case final url?) unawaited(Native.openLink(url));
    if (target?.chapter case final to?) _jumpTo(to);
  }

  @override
  void turnVertically(int delta) {
    _fromBelow = delta < 0 && !isScroll;
    turn(delta);
  }

  @override
  void turn(int delta) {
    turned();
    if (isScroll) return slide(delta * math.max(_view.height - 60, 80));
    final now = sheet;
    final next = switch (delta) {
      1 => now.last + 1,
      -1 => now.first - 1,
      _ => page + delta,
    };
    if (next < 0 || next >= sizes.length) {
      _fromBelow = false;
      return;
    }
    moved((chapter: sheetOf(next).first, offset: 0));
    _show();
    notifyListeners();
  }
}
