part of '../paged_reader.dart';

/// Search.
mixin _Searching on _PagedBase, _Turning {
  /// The last hit shown.
  SearchHit? found;

  @override
  Stream<SearchStep> search(String wanted) async* {
    var count = 0;
    for (var page = 0; page < sizes.length && !isGone && count < Reader.maxHits; page++) {
      var all = const <Word>[];
      try {
        all = await _book.words(page);
      } catch (_) {
        // A page without text has nothing to find.
      }
      final text = StringBuffer();
      final starts = <int>[];
      for (final (i, w) in all.indexed) {
        if (i > 0 && !all[i - 1].joins) text.write(' ');
        starts.add(text.length);
        text.write(w.text);
      }
      final whole = text.toString();
      final hits = [
        for (final (from, to) in findAll(whole, wanted))
          SearchHit(
            whole,
            from,
            to,
            chapter: page,
            areas: [
              for (final (i, w) in all.indexed)
                if (starts[i] < to && starts[i] + w.text.length > from)
                  _part(w, math.max(from - starts[i], 0), math.min(to - starts[i], w.text.length)),
            ],
          ),
      ];
      count += hits.length;
      yield (hits: hits, done: (page + 1) / sizes.length);
    }
  }

  /// Some letters of a word, in shares of the page.
  static Rect _part(Word w, int from, int to) => Rect.fromLTRB(
    w.edges[from],
    w.top,
    to < w.edges.length ? w.edges[to] : w.right,
    w.bottom,
  );

  @override
  void showHit(SearchHit hit) {
    found = hit;
    _reveal(hit.chapter, hit.areas.firstOrNull?.top ?? 0);
    notifyListeners();
  }

  /// Goes to a spot of a page, [down] being its share of the height.
  void _reveal(int page, double down) {
    if (!isScroll) return _jumpTo(page);
    final from = (from: place, page: this.page + 1);
    // A little of what is above stays in sight.
    goTo(page, ((down - .15) * 10000).round().clamp(0, 9999));
    if (place.chapter != from.from.chapter) remember(from);
  }

  @override
  void clearFound() {
    if (found == null) return;
    found = null;
    notifyListeners();
  }
}
