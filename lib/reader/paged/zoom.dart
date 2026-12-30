part of '../paged_reader.dart';

const _steps = [1.0, 1.25, 1.5, 2.0, 3.0, 4.0, 6.0, 8.0];

/// Zooming and moving a page.
mixin _Zooming on _PagedBase, _Geometry, _Strip, _Rendering {
  // Zoom

  Timer? _settle;

  @override
  void zoomBy(double factor, Offset at) {
    var to = (zoom * factor).clamp(1.0, PagedReader.maxZoom);
    if (to == zoom || visible.isEmpty) return;
    if (to < 1.02 && factor < 1) to = 1;
    final spot = isScroll ? _stripAt(at.dy) : null;
    _origin = at - (at - _origin) * (to / zoom);
    look = look.copyWith(zoom: to);
    if (spot != null) {
      _hold(spot, at.dy);
      _follow();
      _showStrip();
    }
    _origin = _clamp(_origin);
    notifyListeners();
    _keepSoon();
    _settle?.cancel();
    _settle = Timer(const Duration(milliseconds: 120), () {
      _sharpen();
      onLook?.call(look);
    });
  }

  @override
  void zoomTo(double to) => zoomBy(to / zoom, _view.center(Offset.zero));

  /// Makes the pages on screen as wide as the window, and shows their top.
  void fitWidth() {
    if (visible.isEmpty || _view.isEmpty) return;
    final gaps = isScroll ? 0.0 : _gap * (visible.length - 1);
    final width = isScroll ? _column : _fitted(visible).width;
    zoomTo(((_view.width - gaps) / width).clamp(1.0, PagedReader.maxZoom));
    final size = isScroll ? Size(width * zoom, 0) : _sheetSize(visible);
    _origin = _clamp(Offset((_view.width - size.width) / 2, isScroll ? _origin.dy : _safe));
    _keepSoon();
    _sharpen();
    notifyListeners();
  }

  @override
  void zoomStep(int direction) {
    final to = switch (direction) {
      0 => 1.0,
      > 0 => _steps.firstWhere((s) => s > zoom * 1.01, orElse: () => PagedReader.maxZoom),
      _ => _steps.lastWhere((s) => s < zoom * .99, orElse: () => 1),
    };
    zoomBy(to / zoom, _view.center(Offset.zero));
  }

  @override
  bool panBy(Offset delta) {
    if ((zoom <= 1 && !isScroll) || visible.isEmpty) return false;
    final to = _clamp(_origin + delta);
    if ((to - _origin).distanceSquared < .01) return false;
    if (isScroll) scrolled(to.dy - _origin.dy, _view.height);
    _origin = to;
    _keepSoon();
    if (isScroll) {
      _follow();
      _showStrip();
      notifyListeners();
      return true;
    }
    notifyListeners();
    _sharpen();
    return true;
  }
}
