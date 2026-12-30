part of '../flow_reader.dart';

/// Setting the text for the view, its size, pictures and turning.
mixin _Arranging on _FlowBase, _Sheets, _Counting, _Loading, _Scrolling {
  static const _sizes = [12.0, 14.0, 16.0, 18.0, 20.0, 22.0, 25.0, 28.0, 32.0, 36.0, 42.0];

  @override
  String get zoomLabel => '${fontSize.round()}';

  /// A pinch adds up until it is worth the next text size.
  double _pinch = 1;

  @override
  void zoomBy(double factor, Offset at) {
    _pinch *= factor;
    if (_pinch > 1.12 || _pinch < 1 / 1.12) zoomStep(_pinch > 1 ? 1 : -1);
  }

  @override
  void zoomStep(int direction) {
    _pinch = 1;
    _setSize(switch (direction) {
      0 => _normalSize,
      > 0 => _sizes.firstWhere((s) => s > fontSize + .1, orElse: () => _sizes.last),
      _ => _sizes.lastWhere((s) => s < fontSize - .1, orElse: () => _sizes.first),
    });
  }

  /// Any whole size, not only those of the steps.
  @override
  void zoomTo(double to) =>
      _setSize((to * _normalSize).clamp(_sizes.first, _sizes.last).roundToDouble());

  void _setSize(double size) {
    if ((size - fontSize).abs() < .01) return;
    look = look.copyWith(zoom: size / _normalSize);
    onLook?.call(look);
    if (_view.isEmpty) return;
    _arrange();
    _loadPictures();
    notifyListeners();
  }

  /// Average characters in the longest line. The rest of the window becomes margins.
  static const _lineLengths = [78.0, 68.0, 58.0];
  static const _sides = [40.0, 56.0, 88.0];

  /// Called while the view is being built, before it reads [layout].
  void _fit(Size view, Palette palette, double ratio) {
    if (view == _view && palette == _palette && ratio == _ratio && layout != null) return;
    _view = view;
    _palette = palette;
    _ratio = ratio;
    _arrange();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!isGone) _loadPictures();
    });
  }

  @override
  void _arrange() {
    if (_view.isEmpty || _part == null) return;
    final height = math.max(_view.height - _top * 2, 80.0);
    FlowStyle style(double width, {bool isEndless = false}) => FlowStyle(
      size: Size(width, height),
      palette: _palette,
      fontSize: fontSize,
      lineHeight: _options.lineHeight,
      justify: _options.justify,
      typeface: _options.typeface,
      bookFonts: _fonts,
      isEndless: isEndless,
    );
    final side = _sides[_options.margins];
    _gutter = (side * 1.3).roundToDouble();
    final best = style(0).columnWidth(_lineLengths[_options.margins], isCyrillic: _isCyrillic);
    final inside = _view.width - side * 2;
    columns = isScroll
        ? 1
        : spread.columns ??
        // A column may be a quarter narrower than the best one.
        ((inside + _gutter) / (best * .75 + _gutter)).floor().clamp(1, Reader.maxColumns);
    final room = (inside - _gutter * (columns - 1)) / columns;
    final width = math.max(math.min(room, best), 120.0).floorToDouble();
    _left = ((_view.width - width) / 2).roundToDouble();
    _pageStyle = style(width);
    final own = style(width, isEndless: isScroll);
    // Those out of sight are set again when they are needed.
    _keep([
      for (final p in _parts)
        if (p == _part || (p.layout != null && p.bottom > 0 && p.top < _view.height)) p,
    ]);
    for (final p in _parts) {
      final old = p.layout;
      p.layout = FlowLayout(p.content, own);
      old?.dispose();
    }
    _clear();
    if (_arriving case final find?) {
      place = (chapter: chapter, offset: find(layout!));
      _arriving = null;
    }
    if (isScroll) {
      _part!.top = _top - layout!.topOf(place.offset) - _shift;
      _stack();
      _fill();
    } else {
      page = layout!.pageAt(place.offset);
    }
    // Another chapter or a new color changes no counts.
    if (_counter?.style.hasSamePages(_pageStyle) ?? false) {
      if (!_isNewContent) {
        if (!isScroll) _counter!.put(chapter, layout!);
        return;
      }
    }
    _startCounting();
    _countedOptions = _options;
  }

  ReadingOptions? _countedOptions;
  bool get _isNewContent => _countedOptions != _options;

  /// Scales the pictures on these pages and next to them to the pixels they cover.
  @override
  void _loadPictures() {
    final waits = <Future<void>>[];
    void load(FlowPart part, String src, Rect rect, {required bool isShown}) {
      final width = (rect.width * _ratio).round(), height = (rect.height * _ratio).round();
      final key = '$src $width $height';
      if (!part._wanted.add(key)) return;
      final loading = _book
          .picture(chapter: part.index, src: src, width: width, height: height)
          .then((p) {
            if (isGone || !_parts.contains(part) || !part._wanted.contains(key)) {
              return p.dispose();
            }
            part.drop(src);
            part._wanted.add(key);
            part.pictures[src] = toImage(p);
            notifyListeners();
          }, onError: (_) {});
      if (isShown) waits.add(loading);
    }

    if (isScroll) {
      final view = Rect.fromLTRB(0, 0, _view.width, _view.height);
      for (final part in _parts) {
        final near = <String>{};
        for (final s in part.layout!.pages.first.slices) {
          final top = part.top + s.top, bottom = top + s.height;
          if (bottom < -_view.height * 3 || top > _view.height * 4) continue;
          for (final (src, rect) in s.pictures) {
            near.add(src);
            if (bottom < -_view.height || top > _view.height * 2) continue;
            final at = rect.translate(_left, part.top);
            load(part, src, rect, isShown: at.overlaps(view));
          }
        }
        part.pictures.keys.where((src) => !near.contains(src)).toList().forEach(part.drop);
      }
    } else {
      final pages = layout!.pages, now = sheet;
      for (var i = now.first - columns; i <= now.last + columns; i++) {
        if (i < 0 || i >= pages.length) continue;
        for (final s in pages[i].slices) {
          for (final (src, rect) in s.pictures) {
            load(_part!, src, rect, isShown: now.contains(i));
          }
        }
      }
    }
    Future.wait(waits).then((_) => setReady());
  }

  @override
  void turn(int delta) {
    final pages = layout?.pages.length ?? 0;
    if (_isLoading || pages == 0) return;
    _lastMove.reset();
    turned();
    if (isScroll) {
      // Two lines stay in sight.
      final step = _view.height - _top - fontSize * _options.lineHeight * 2;
      return slide(delta * math.max(step, 80));
    }
    final now = sheet;
    final next = delta > 0 ? now.last + delta : now.first + delta;
    if (next >= 0 && next < pages) {
      _go(_part!, layout!.pages[sheetOf(next).first].start);
    } else if (next < 0 && chapter > 0) {
      _load(chapter - 1, find: (l) => l.pages.last.start, isMove: true);
    } else if (next >= pages && chapter + 1 < _chapters) {
      _load(chapter + 1, isMove: true);
    }
  }
}
