part of '../flow_reader.dart';

/// Search.
mixin _Searching on _FlowBase, _Loading {
  /// The last hit shown.
  SearchHit? found;

  @override
  Stream<SearchStep> search(String wanted) async* {
    var count = 0;
    for (var c = 0; c < _chapters && !isGone && count < Reader.maxHits; c++) {
      var hits = const <SearchHit>[];
      try {
        final content = await _read(c, _options);
        if (isGone) return;
        final set = await layGently(content, _pageStyle, () => isGone);
        if (set == null) return;
        final (text, offsetAt) = set.searchable();
        hits = [
          for (final (from, to) in findAll(text, wanted))
            SearchHit(
              text,
              from,
              to,
              chapter: c,
              offset: offsetAt(from),
              end: offsetAt(to - 1) + 1,
            ),
        ];
        set.dispose();
      } catch (e) {
        debugPrint('search in chapter $c: $e');
      }
      count += hits.length;
      yield (hits: hits, done: (c + 1) / _chapters);
    }
  }

  @override
  void showHit(SearchHit hit) {
    found = hit;
    unawaited(_jumpTo(hit.chapter, (_) => hit.offset));
    notifyListeners();
  }

  @override
  void clearFound() {
    if (found == null) return;
    found = null;
    notifyListeners();
  }
}
