part of '../paged_reader.dart';

/// Where the pages are in the view.
mixin _Geometry on _PagedBase {
  List<int> get sheet => sheetOf(page);
  List<int> sheetOf(int page) {
    final count = columns;
    if (count < 2) return [page];
    // With the first page alone, groups begin at the second one.
    final shift = isCoverAlone ? 1 : 0;
    if (page < shift) return [page];
    final first = page - (page - shift) % count;
    return [for (var p = first; p < math.min(first + count, sizes.length); p++) p];
  }

  /// Pages next to each other: as the user chose, or as many as fit at nearly the size
  /// of one.
  int get columns {
    if (isScroll) return 1;
    if (spread.columns case final chosen?) return chosen;
    if (_view.isEmpty) return 1;
    double height(int count) => math.min(
      _view.height - 16,
      (_view.width - 112 - _gap * (count - 1)) / (_usualAspect * count),
    );
    var count = 1;
    while (count < Reader.maxColumns && height(count + 1) > height(1) * .9) {
      count++;
    }
    return count;
  }

  bool get isDouble => columns > 1;

  @override
  bool get isFlow => false;
  @override
  double get progress =>
      sizes.length < 2 ? 1 : ((_isAtEnd ? sizes.length : sheet.last + 1)) / sizes.length;
  bool get _isAtEnd =>
      isScroll && !_view.isEmpty && _origin.dy + _stripTop(sizes.length) <= _view.height;

  // Geometry

  double _aspect(int page) => sizes[page].width / sizes[page].height;

  /// The sheet with all of it in view.
  Size _fitted(List<int> pages) {
    final aspect = pages.fold(0.0, (a, p) => a + _aspect(p));
    final room = _view.width - 112 - _gap * (pages.length - 1);
    final height = math.min(_view.height - 16, room / aspect);
    return Size(height * aspect, height);
  }

  double _snap(double v) => (v * ratio).roundToDouble() / ratio;

  /// Where the visible pages are in the view, on whole pixels.
  List<(int, Rect)> get boxes {
    if (isScroll) return [for (final p in visible) (p, _stripBox(p))];
    final size = _fitted(visible) * zoom;
    var x = _origin.dx - _gap;
    return [
      for (final p in visible)
        (
          p,
          Rect.fromLTRB(
            _snap(x += _gap),
            _snap(_origin.dy),
            _snap(x += size.height * _aspect(p)),
            _snap(_origin.dy + size.height),
          ),
        ),
    ];
  }

  @override
  Offset _clamp(Offset o) {
    final size = isScroll
        ? Size(_column * zoom, _stripTop(sizes.length) - _gap)
        : _sheetSize(visible);
    // What is larger than the view can be moved a little past its edges, so that it
    // does not have to touch the window. The zoom stays as chosen.
    // A page made as wide as the window sits in it exactly, with no room past it.
    final isFitted = (size.width - _view.width).abs() <= 1;
    final safe = isFitted ? 0.0 : _safe;
    double axis(double at, double view, double content) =>
        content <= view + 1 ? (view - content) / 2 : at.clamp(view - content - safe, safe);
    if (isScroll) {
      final edge = isFitted ? 0.0 : (size.width > _view.width ? _safe : _edge);
      final least = math.min(_view.height - edge - size.height, edge);
      return Offset(axis(o.dx, _view.width, size.width), o.dy.clamp(least, edge));
    }
    return Offset(axis(o.dx, _view.width, size.width), axis(o.dy, _view.height, size.height));
  }

  /// The zoom at which these pages are as wide as the window.
  double _zoomToFill(List<int> pages) {
    final gaps = isScroll ? 0.0 : _gap * (pages.length - 1);
    final width = isScroll ? _column : _fitted(pages).width;
    return ((_view.width - gaps) / width).clamp(1.0, PagedReader.maxZoom);
  }

  bool _fills(Size view) {
    if (visible.isEmpty || zoom <= 1) return false;
    final width = isScroll ? _column * zoom : _sheetSize(visible).width;
    return (width - view.width).abs() <= 1.5;
  }

  /// Keeps pages that are to fill the window doing so, as they or the window change.
  void _refill() {
    if (!_isFilling || visible.isEmpty || _view.isEmpty) return;
    final to = _zoomToFill(visible);
    if (to != zoom) look = look.copyWith(zoom: to);
  }

  /// As the user chose it: 0 none, 1 smaller, 2 bigger. Until then pages side by side
  /// touch, and those of a long page are a little apart.
  int? _chosenGap;
  int get gapLevel => _chosenGap ?? (isScroll ? 1 : 0);
  double get _gap => const [0.0, 14.0, 40.0][gapLevel];

  set chosenGap(int? to) {
    if (to == _chosenGap) return;
    _chosenGap = to;
    onPagesChanged();
    notifyListeners();
  }

  /// The pages of a sheet with the space between them, at the current zoom.
  Size _sheetSize(List<int> pages) {
    final size = _fitted(pages) * zoom;
    return Size(size.width + _gap * (pages.length - 1), size.height);
  }

  /// Width of the pages at the normal zoom: easy to read, and never wider than the window.
  double get _column => (_view.width - 112).clamp(120, 860).toDouble();

  /// Heights of all the pages before each, when pages are one point wide.
  late final List<double> _above = () {
    var sum = 0.0;
    return [0.0, for (final s in sizes) sum += s.height / s.width];
  }();

  /// From the top of the strip.
  double _stripTop(int page) => _above[page] * _column * zoom + page * _gap;

  Rect _stripBox(int page) {
    final width = _column * zoom, top = _origin.dy + _stripTop(page);
    return Rect.fromLTRB(
      _snap(_origin.dx),
      _snap(top),
      _snap(_origin.dx + width),
      _snap(top + width / _aspect(page)),
    );
  }

  /// The page at a height of the view, and how far down the page that is.
  (int, double) _stripAt(double y) {
    final at = y - _origin.dy;
    var low = 0, high = sizes.length - 1;
    while (low < high) {
      final middle = (low + high + 1) ~/ 2;
      _stripTop(middle) <= at ? low = middle : high = middle - 1;
    }
    return (low, (at - _stripTop(low)) / (_column * zoom / _aspect(low)));
  }

  /// Puts a part of a page at a height of the view.
  void _hold((int, double) spot, double y) {
    final (page, share) = spot;
    final top = _stripTop(page) + share * _column * zoom / _aspect(page);
    _origin = _clamp(Offset(_origin.dx, y - top));
  }

  int _pixels(int page) => isScroll
      ? (_column * ratio).round()
      : (_fitted(sheetOf(page)).height * _aspect(page) * ratio).round();

  /// The spot of the sheet in the middle of a view of this size, as shares of the sheet.
  Offset _spotIn(Size view) {
    final size = isScroll ? Size(_column * zoom, 1) : _sheetSize(visible);
    final from = view.center(Offset.zero) - _origin;
    // The long strip has its own place from top to bottom.
    return Offset(from.dx / size.width, isScroll ? look.pan.dy : from.dy / size.height);
  }
}
