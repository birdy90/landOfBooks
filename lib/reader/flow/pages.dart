part of '../flow_reader.dart';

/// Pages next to each other, and what of them is in the view.
mixin _Sheets on _FlowBase {
  /// Pages of the chapter on screen. Pairs are counted from the start of the chapter, so
  /// a chapter always begins on the left.
  List<int> get sheet => sheetOf(page);
  List<int> sheetOf(int page) {
    if (isScroll) return const [0];
    final pages = layout?.pages.length ?? 0;
    if (!isDouble) return [page];
    final shift = _isCoverAlone ? 1 : 0;
    if (page < shift) return [page];
    final first = page - (page - shift) % columns;
    return [for (var p = first; p < math.max(math.min(first + columns, pages), first + 1); p++) p];
  }

  @override
  Spread get defaultSpread => Spread.auto;

  @override
  void onPagesChanged() {
    if (_part == null || _view.isEmpty) return;
    _keep([_part!]);
    _arrange();
    _loadPictures();
  }

  /// Where each page of [sheet] is in the view.
  List<Offset> get origins {
    final width = layout!.style.size.width, pages = sheet;
    double at(double total) => ((_view.width - total) / 2).roundToDouble();
    if (!isDouble || (_isCoverAlone && page == 0)) return [Offset(at(width), _top)];
    final left = at(width * columns + _gutter * (columns - 1));
    return [for (var i = 0; i < pages.length; i++) Offset(left + i * (width + _gutter), _top)];
  }

  /// What is on screen now.
  Iterable<ShownPage> get shown sync* {
    if (layout == null) return;
    if (!isScroll) {
      final at = origins;
      for (final (i, page) in sheet.indexed) {
        yield (part: _part!, page: page, at: at[i]);
      }
      return;
    }
    for (final p in _parts) {
      if (p.bottom < 0 || p.top > _view.height) continue;
      yield (part: p, page: 0, at: Offset(_left, _snap(p.top)));
    }
  }
}
