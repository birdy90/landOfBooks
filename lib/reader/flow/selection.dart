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

  @override
  void dragStart(Offset at) => _from = _to = _spotAt(at);

  @override
  void dragTo(Offset at, Offset delta) {
    if (_from == null) return;
    final to = _spotAt(at);
    if (to == null || to == _to) return;
    _to = to;
    hit = null;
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
