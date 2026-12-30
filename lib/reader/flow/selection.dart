part of '../flow_reader.dart';

/// Words and selection.
mixin _Selecting on _FlowBase, _Sheets {
  /// The page under a point of the view, or the nearest one.
  ShownPage? _pageUnder(Offset local) {
    final all = shown.toList();
    if (all.isEmpty) return null;
    if (isScroll) {
      return all.lastWhere((p) => p.at.dy <= local.dy, orElse: () => all.first);
    }
    return all.lastWhere((p) => local.dx > p.at.dx - _gutter / 2, orElse: () => all.first);
  }

  @override
  FoundWord? markWord(Offset global) {
    final render = pageKey.currentContext?.findRenderObject() as RenderBox?;
    if (render == null || layout == null) return null;
    final local = render.globalToLocal(global);
    final under = _pageUnder(local);
    _clear();
    if (under == null) return null;
    final set = under.part.layout!;
    hit = set.pages[under.page].wordAt(local - under.at, set);
    _hitPage = (under.part.index, under.page);
    notifyListeners();
    final word = hit;
    if (word == null) return null;
    return (
      text: Reader.bareWord(word.text),
      baseline: render.localToGlobal(under.at + word.baseline),
      fontSize: word.fontSize,
    );
  }

  @override
  bool get hasSelection => _selection != null;

  BookSpot? _spotAt(Offset at) {
    final under = _pageUnder(at);
    final spot = under?.part.layout!.pages[under.page].spotAt(at - under.at);
    return spot == null ? null : (chapter: under!.part.index, spot: spot);
  }

  /// The drag takes the page along instead of selecting.
  bool _isMoving = false;

  /// The page and the piece of text under a point of the view.
  (ShownPage, LaidBlock)? _blockAt(Offset at) {
    final under = _pageUnder(at);
    if (under == null) return null;
    for (final s in under.part.layout!.pages[under.page].slices) {
      if (s.block.painter != null && s.rect.inflate(4).contains(at - under.at)) {
        return (under, s.block);
      }
    }
    return null;
  }

  @override
  void dragStart(Offset at, {bool canMove = false}) {
    _isMoving = canMove && isScroll && _blockAt(at) == null;
    _from = _to = _isMoving ? null : _spotAt(at);
  }

  @override
  void dragTo(Offset at, Offset delta) {
    if (_isMoving) {
      panBy(delta);
      return;
    }
    if (_from == null) return;
    final to = _spotAt(at);
    if (to == null || to == _to) return;
    _to = to;
    hit = null;
    notifyListeners();
  }

  @override
  void selectParagraph(Offset at) {
    final found = _blockAt(at);
    if (found == null) return;
    final (under, block) = found;
    final blocks = under.part.layout!.blocks;
    // A paragraph may be cut to flow around something.
    var first = block.index, last = block.index;
    while (first > 0 && blocks[first].isJoined) {
      first--;
    }
    while (last + 1 < blocks.length && blocks[last + 1].isJoined) {
      last++;
    }
    final end = blocks[last].painter?.plainText.length;
    if (end == null) return;
    _clear();
    _from = (chapter: under.part.index, spot: (block: first, offset: 0));
    _to = (chapter: under.part.index, spot: (block: last, offset: end));
    notifyListeners();
  }

  @override
  String get selectedText {
    if (_selection == null) return Reader.bareWord(hit?.text ?? '');
    return [
      for (final p in _parts)
        if (_selectedIn(p.index) case (final a, final b)) p.layout!.textBetween(a, b),
    ].join('\n');
  }

  @override
  void clearMark() {
    if (hit == null && _from == null && note == null) return;
    _clear();
    notifyListeners();
  }
}
