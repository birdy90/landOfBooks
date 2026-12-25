part of '../flow_reader.dart';

/// The pages of the whole book, and the contents by them.
mixin _Counting on _FlowBase, _Sheets {
  PageCounter? _counter;
  Timer? _countSoon;
  final _lastMove = Stopwatch()..start();

  /// Pages of each chapter; those not counted yet are judged by their length.
  List<int> get _pages {
    final weights = _weights, counted = _counter?.pages;
    if (weights == null || counted == null) return const [];
    var pages = 0, weight = 0;
    for (final (i, n) in counted.indexed) {
      if (n == null) continue;
      pages += n;
      weight += weights[i];
    }
    if (weight == 0 && isScroll && layout != null) {
      // Nothing is counted yet, but the height of this chapter is known.
      pages = (layout!.height / _pageStyle.size.height).ceil();
      weight = weights[chapter];
    }
    final rate = weight == 0 ? 0 : pages / weight;
    return [for (final (i, n) in counted.indexed) n ?? math.max(1, (weights[i] * rate).round())];
  }

  @override
  bool get isCounted => _counter?.isDone ?? false;
  @override
  int get pageCount => _pages.fold(0, (a, b) => a + b);
  @override
  int get globalPage {
    final pages = _pages, before = pages.take(chapter).fold(0, (a, b) => a + b);
    if (!isScroll) return before + sheet.first;
    return pages.isEmpty ? 0 : before + _scrolledPage;
  }

  /// Scrolled text has no pages of its own, so they are counted as if it had.
  int get _scrolledPage {
    final pages = _pages, length = layout?.length ?? 0;
    if (pages.isEmpty || length == 0) return 0;
    return (pages[chapter] * place.offset / length).floor().clamp(0, pages[chapter] - 1);
  }

  @override
  void goToPage(int page) {
    final pages = _pages;
    var left = page.clamp(0, math.max(pageCount - 1, 0));
    for (final (c, n) in pages.indexed) {
      if (left < n) {
        // An estimated chapter may turn out longer or shorter.
        final share = left / n;
        _jumpTo(
          c,
          (l) => isScroll
              ? (share * l.length).ceil()
              : l.pages[(share * l.pages.length).round().clamp(0, l.pages.length - 1)].start,
        );
        return;
      }
      left -= n;
    }
  }

  void _startCounting() {
    _counter?.cancel();
    final style = _pageStyle, options = _options;
    final setup = [
      'v2',
      style.size.width,
      style.size.height,
      style.fontSize,
      style.lineHeight,
      style.typeface.name,
      if (options.bookStyles) 'styles',
      if (options.hyphens) 'hyphens',
    ].join(' ');
    final counter = _counter = PageCounter(
      store: _counts,
      setup: setup,
      style: style,
      toc: _toc,
      chapters: _chapters,
      load: (i) => _read(i, options),
      isBusy: () => _lastMove.elapsedMilliseconds < 400,
      onProgress: notifyListeners,
    );
    if (!isScroll) counter.put(chapter, layout!);
    // Resizing a window makes a new setup for every frame.
    _countSoon?.cancel();
    _countSoon = Timer(const Duration(milliseconds: 500), counter.run);
  }

  // Contents

  @override
  late final headings = Future.value([for (final t in _toc) (title: t.title, depth: t.depth)]);

  @override
  int? headingPage(int index) {
    final c = _toc[index].chapter, pages = _pages;
    if (c == null || pages.isEmpty) return null;
    final inside = c == chapter && !isScroll
        ? layout?.pageOf(_toc[index].fragment)
        : _counter?.tocPages[index];
    return pages.take(c).fold(0, (a, b) => a + b) + (inside ?? 0);
  }

  @override
  int get currentHeading {
    var best = -1;
    for (final (i, t) in _toc.indexed) {
      final c = t.chapter;
      if (c == null || c > chapter) continue;
      if (c < chapter) {
        best = i;
      } else if (layout case final l?) {
        final isRead = isScroll
            ? l.startOf(t.fragment) <= place.offset
            : l.pageOf(t.fragment) <= sheet.last;
        if (isRead) best = i;
      }
    }
    return best;
  }

  @override
  void goToHeading(int index) {
    final t = _toc[index];
    if (t.chapter case final c?) _jumpTo(c, (l) => l.startOf(t.fragment));
  }
}
