part of '../flow_reader.dart';

/// Chapters as one long page.
mixin _Scrolling on _FlowBase, _Sheets, _Loading {
  bool _isFilling = false;

  /// Puts the other chapters above and below the current one, and lets no empty space in
  /// after the end.
  @override
  void _stack() {
    final at = _parts.indexOf(_part!);
    void spread() {
      for (var i = at + 1; i < _parts.length; i++) {
        _parts[i].top = _parts[i - 1].bottom + _between;
      }
      for (var i = at - 1; i >= 0; i--) {
        _parts[i].top = _parts[i + 1].top - _between - _parts[i].layout!.height;
      }
    }

    spread();
    if (_parts.last.index != _chapters - 1) return;
    final free = _view.height - _bottom - _parts.last.bottom;
    final hidden = _top - _parts.first.top;
    if (free <= 0 || hidden <= 0) return;
    _part!.top += math.min(free, hidden);
    spread();
  }

  /// Loads chapters until there is something to scroll to on both sides.
  @override
  Future<void> _fill() async {
    if (_isFilling) return;
    _isFilling = true;
    try {
      while (!isGone && isScroll && _parts.isNotEmpty) {
        final first = _parts.first, last = _parts.last, epoch = _epoch;
        final int next;
        if (last.index + 1 < _chapters && last.bottom < _view.height * 2.5) {
          next = last.index + 1;
        } else if (first.index > 0 && first.top > -_view.height * 1.5) {
          next = first.index - 1;
        } else {
          return;
        }
        final content = await _read(next, _options);
        if (isGone || epoch != _epoch) continue;
        final style = layout!.style;
        final set = await layGently(content, style, () => isGone || epoch != _epoch);
        if (set == null) continue;
        if (isGone || epoch != _epoch) {
          set.dispose();
          continue;
        }
        final part = FlowPart(next, content)..layout = set;
        _parts = next > chapter ? [..._parts, part] : [part, ..._parts];
        _stack();
        _loadPictures();
        notifyListeners();
      }
    } finally {
      _isFilling = false;
    }
  }

  @override
  bool panBy(Offset delta) {
    if (!isScroll || layout == null) return false;
    final highest = _top - _parts.first.top;
    final lowest = math.min(_view.height - _bottom - _parts.last.bottom, highest);
    final by = delta.dy.clamp(lowest, highest);
    if (by.abs() < .01) return false;
    scrolled(by, _view.height);
    for (final p in _parts) {
      p.top += by;
    }
    note = null;
    _lastMove.reset();
    _part = _parts.lastWhere((p) => p.top - _between <= _top + 1, orElse: () => _parts.first);
    final y = _top - _part!.top;
    final now = (chapter: chapter, offset: layout!.offsetAt(y));
    if (now != place) moved(now);
    _shift = y - layout!.topOf(place.offset);
    keepSpot(Offset(_spotKey(savedPlace), y - layout!.topOf(_savedOffset)));
    _forget();
    _fill();
    _loadPictures();
    notifyListeners();
    return true;
  }

  /// Lets go of what is far away. Selected chapters stay, their text may be copied.
  void _forget() {
    final far = _view.height * 4, ends = _selection;
    bool isFar(FlowPart p) =>
        p != _part &&
        (p.bottom < -far || p.top > _view.height + far) &&
        (ends == null || p.index < ends.$1.chapter || p.index > ends.$2.chapter);
    if (!_parts.any(isFar)) return;
    // No gaps: only from the ends.
    var first = 0, last = _parts.length;
    while (isFar(_parts[first])) {
      first++;
    }
    while (isFar(_parts[last - 1])) {
      last--;
    }
    _keep(_parts.sublist(first, last));
  }
}
