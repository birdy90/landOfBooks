part of '../paged_reader.dart';

/// Words and selection.
mixin _Selecting on _PagedBase, _Geometry, _Rendering {
  /// The letter nearest to a point, on the page under it. With [isOnText], only if the
  /// point is on a word.
  TextSpot? _spotAt(Offset at, {bool isOnText = false}) {
    TextSpot? best;
    var least = double.infinity;
    for (final (page, box) in boxes) {
      if (!box.inflate(isOnText ? 0 : 40).contains(at) && boxes.length > 1) continue;
      for (final (n, w) in (words[page] ?? const <Word>[]).indexed) {
        final r = _wordBox(box, w);
        final dx = math.max(math.max(r.left - at.dx, at.dx - r.right), 0.0);
        final dy = math.max(math.max(r.top - at.dy, at.dy - r.bottom), 0.0);
        if (isOnText && (dx > 2 || dy > 2)) continue;
        // The right line matters more than the nearest word.
        final distance = dy * 8 + dx;
        if (distance >= least) continue;
        least = distance;
        final x = (at.dx - box.left) / box.width;
        // A letter counts once the pointer is past its middle.
        var letter = 0;
        for (var c = 0; c < w.edges.length; c++) {
          final right = c + 1 < w.edges.length ? w.edges[c + 1] : w.right;
          if (x > (w.edges[c] + right) / 2) letter = c + 1;
        }
        best = (page: page, word: n, letter: letter);
      }
    }
    return best;
  }

  static int _order(TextSpot a, TextSpot b) => a.page != b.page
      ? a.page - b.page
      : a.word != b.word
      ? a.word - b.word
      : a.letter - b.letter;

  static Rect _wordBox(Rect box, Word w) => Rect.fromLTRB(
    box.left + w.left * box.width,
    box.top + w.top * box.height,
    box.left + w.right * box.width,
    box.top + w.bottom * box.height,
  );

  /// Selected parts of words, in reading order.
  Iterable<({int page, Word word, int from, int to})> get selection sync* {
    var a = _from, b = _to;
    if (a == null || b == null) return;
    if (_order(a, b) > 0) (a, b) = (b, a);
    for (var page = a.page; page <= b.page; page++) {
      final all = words[page] ?? const <Word>[];
      final first = page == a.page ? a.word : 0;
      final last = page == b.page ? b.word : all.length - 1;
      for (var n = first; n <= last && n < all.length; n++) {
        final from = page == a.page && n == a.word ? a.letter : 0;
        final to = page == b.page && n == b.word ? b.letter : all[n].text.length;
        if (from < to) yield (page: page, word: all[n], from: from, to: to);
      }
    }
  }

  static bool _isSameLine(Word a, Word b) =>
      b.left >= a.left && b.top < (a.top + a.bottom) / 2 && b.bottom > (a.top + a.bottom) / 2;

  @override
  bool get hasSelection => selection.isNotEmpty;

  @override
  String get selectedText {
    final out = StringBuffer();
    ({int page, Word word, int from, int to})? last;
    for (final s in selection) {
      if (last != null) {
        final isSameLine = last.page == s.page && _isSameLine(last.word, s.word);
        final isBroken = last.word.joins && last.to == last.word.text.length;
        if (!isBroken || isSameLine) out.write(isSameLine ? ' ' : '\n');
      }
      out.write(s.word.text.substring(s.from, s.to));
      last = s;
    }
    return out.isEmpty ? Reader.bareWord(hit?.word.text ?? '') : out.toString();
  }

  /// Boxes to paint behind the selection on a page, without gaps between words.
  List<Rect> selectionBoxes(int page, Rect box) {
    final out = <Rect>[];
    Word? last;
    for (final s in selection.where((s) => s.page == page)) {
      final w = s.word, r = _wordBox(box, w);
      final left = box.left + w.edges[s.from] * box.width;
      final right = s.to < w.edges.length ? box.left + w.edges[s.to] * box.width : r.right;
      final part = Rect.fromLTRB(left, r.top, right, r.bottom);
      if (last != null && _isSameLine(last, w)) {
        out.last = out.last.expandToInclude(part);
      } else {
        out.add(part);
      }
      last = w;
    }
    return out;
  }

  bool _canMove = false;

  @override
  void dragStart(Offset at, {bool canMove = false}) {
    _from = _to = _spotAt(at, isOnText: true);
    _isSelecting = _from != null;
    _canMove = canMove;
    _drawn = null;
    _drawFrom = isNoting ? at : null;
    // A note is drawn, not selected.
    if (isNoting) {
      _from = _to = null;
      _isSelecting = false;
    }
  }

  /// Selects when the drag began on text, and otherwise moves the page if it may.
  @override
  void dragTo(Offset at, Offset delta) {
    if (_drawFrom case final corner?) {
      _drawn = _onPage(corner, at)?.$2;
      notifyListeners();
      return;
    }
    if (!_isSelecting) {
      if (_canMove) panBy(delta);
      return;
    }
    final to = _spotAt(at);
    if (to == null || to == _to) return;
    _to = to;
    hit = null;
    notifyListeners();
  }

  @override
  void selectParagraph(Offset at) {
    final spot = _spotAt(at, isOnText: true);
    if (spot == null) return;
    final all = words[spot.page]!;
    final size = sizes[spot.page];
    final (first, last) = paragraphAround(all, spot.word, Size(size.width, size.height));
    _from = (page: spot.page, word: first, letter: 0);
    _to = (page: spot.page, word: last, letter: all[last].text.length);
    _isSelecting = true;
    hit = null;
    notifyListeners();
  }

  /// The rectangle between two points, kept on the page of the first one.
  (int, Rect)? _onPage(Offset from, Offset to) {
    for (final (page, box) in boxes) {
      if (box.contains(from)) return (page, Rect.fromPoints(from, to).intersect(box));
    }
    return null;
  }

  @override
  Rect? get drawnArea => _drawn;

  // Look Up

  @override
  FoundWord? markWord(Offset global) {
    final render = pageKey.currentContext?.findRenderObject() as RenderBox?;
    if (render == null) return null;
    final local = render.globalToLocal(global);
    hit = null;
    for (final (page, box) in boxes) {
      if (!box.contains(local)) continue;
      final x = (local.dx - box.left) / box.width, y = (local.dy - box.top) / box.height;
      final word = words[page]
          ?.where((w) => x >= w.left && x <= w.right && y >= w.top && y <= w.bottom)
          .firstOrNull;
      final text = Reader.bareWord(word?.text ?? '');
      if (word == null || text.isEmpty) break;
      hit = (page: page, word: word);
      notifyListeners();
      final height = (word.bottom - word.top) * box.height;
      // PDF gives no baseline here; it sits about a fifth above the box bottom.
      final baseline = Offset(
        box.left + word.left * box.width,
        box.top + word.bottom * box.height - height * .22,
      );
      return (text: text, baseline: render.localToGlobal(baseline), fontSize: height * .8);
    }
    notifyListeners();
    return null;
  }

  @override
  void clearMark() {
    if (hit == null && _from == null) return;
    hit = null;
    _from = _to = null;
    notifyListeners();
  }
}
