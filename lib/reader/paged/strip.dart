part of '../paged_reader.dart';

/// The pages one under another.
mixin _Strip on _PagedBase, _Geometry {
  /// Goes to [place].
  @override
  void _unroll() => _hold((page, _hidden), _edge);

  /// How much of the page is above the window, in shares of its height. Negative when
  /// the end of the page before is still in view.
  double get _hidden {
    // The exact value is kept together with its page, and counts while it agrees with
    // the place.
    final exact = look.pan.dy - page * _spotStep;
    final isSame = exact.abs() < _spotStep / 2 && _coarse(exact) == place.offset;
    return isSame ? exact : place.offset / 10000;
  }

  static int _coarse(double hidden) => (hidden * 10000).round().clamp(0, 9999);

  void _follow() {
    // The page that takes most of the view, not the last lines of the one before.
    final (page, _) = _stripAt(_view.height / 3);
    final hidden = (_edge - _origin.dy - _stripTop(page)) / (_column * zoom / _aspect(page));
    final now = (chapter: page, offset: _coarse(hidden));
    if (now != place) moved(now);
    keepSpot(Offset(look.pan.dx, page * _spotStep + hidden));
  }
}
