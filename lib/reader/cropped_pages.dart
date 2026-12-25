import 'dart:math' as math;
import 'dart:ui' as ui;

import '../core/rust/page.dart';
import 'page_source.dart';

/// Pages with their empty margins cut off. All are cut alike, so that the text stays the
/// same size from page to page.
class CroppedPages extends PageSource {
  CroppedPages._(this._inner, this._cut, this._whole);

  final PageSource _inner;

  /// What is left of a page, in shares of it.
  final ui.Rect _cut;

  /// Pages that are printed to their edges, such as covers.
  final Set<int> _whole;

  static const _samples = 30, _width = 200;

  /// Looks at pages from all over the book for what has ink on it.
  static Future<PageSource> of(PageSource inner) async {
    final count = inner.sizes.length;
    final step = math.max(1, count / _samples);
    ui.Rect? all;
    final whole = <int>{};
    for (var at = 0.0; at < count; at += step) {
      final page = at.floor();
      try {
        final ink = await _inkOf(inner, page);
        if (ink == null) continue;
        if (ink.width > .96 && ink.height > .96) {
          whole.add(page);
        } else {
          all = all?.expandToInclude(ink) ?? ink;
        }
      } catch (_) {
        // A damaged page says nothing about the margins.
      }
    }
    if (all == null) return inner;
    final cut = all.inflate(.015).intersect(const ui.Rect.fromLTWH(0, 0, 1, 1));
    // Scraps of pages are not worth losing anything for.
    if (cut.width < .25 || cut.height < .25) return inner;
    return CroppedPages._(inner, cut, whole);
  }

  /// The box around everything that differs from the paper, or null for an empty page.
  static Future<ui.Rect?> _inkOf(PageSource inner, int page) async {
    final image = await inner.render(page, _width);
    final width = image.width, height = image.height;
    final bytes = await image.toByteData();
    image.dispose();
    if (bytes == null) return null;
    // The paper is what the corner is made of.
    final corner = (2 * width + 2) * 4;
    final paper = [for (var c = 0; c < 3; c++) bytes.getUint8(corner + c)];
    final columns = List.filled(width, 0), rows = List.filled(height, 0);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        final at = (y * width + x) * 4;
        if ((bytes.getUint8(at) - paper[0]).abs() > 40 ||
            (bytes.getUint8(at + 1) - paper[1]).abs() > 40 ||
            (bytes.getUint8(at + 2) - paper[2]).abs() > 40) {
          columns[x]++;
          rows[y]++;
        }
      }
    }
    // A lone dot is dust on the scan.
    bool isInk(int n) => n > 1;
    final left = columns.indexWhere(isInk), top = rows.indexWhere(isInk);
    if (left < 0 || top < 0) return null;
    return ui.Rect.fromLTRB(
      left / width,
      top / height,
      (columns.lastIndexWhere(isInk) + 1) / width,
      (rows.lastIndexWhere(isInk) + 1) / height,
    );
  }

  @override
  ui.Rect window(int page) =>
      _whole.contains(page) ? const ui.Rect.fromLTWH(0, 0, 1, 1) : _cut;

  @override
  late final List<PageSize> sizes = [
    for (final (i, s) in _inner.sizes.indexed)
      PageSize(width: s.width * window(i).width, height: s.height * window(i).height),
  ];

  /// How wide the original page is when what is left of it is [width] wide.
  int _full(int page, int width) => (width / window(page).width).round();

  @override
  Future<ui.Image> render(int page, int width) {
    if (_whole.contains(page)) return _inner.render(page, width);
    final full = _full(page, width), size = _inner.sizes[page];
    final height = full * size.height / size.width;
    return _inner.renderPart(
      page,
      full,
      Part(
        x: (_cut.left * full).round(),
        y: (_cut.top * height).round(),
        width: width,
        height: math.max(1, (_cut.height * height).round()),
      ),
    );
  }

  @override
  Future<ui.Image> renderPart(int page, int width, Part area) {
    final full = _full(page, width), size = _inner.sizes[page], w = window(page);
    final height = full * size.height / size.width;
    return _inner.renderPart(
      page,
      full,
      Part(
        x: (w.left * full).round() + area.x,
        y: (w.top * height).round() + area.y,
        width: area.width,
        height: area.height,
      ),
    );
  }

  /// A rectangle of the original page as shares of what is shown.
  ui.Rect _shown(ui.Rect r, ui.Rect w) => ui.Rect.fromLTRB(
    (r.left - w.left) / w.width,
    (r.top - w.top) / w.height,
    (r.right - w.left) / w.width,
    (r.bottom - w.top) / w.height,
  );

  @override
  Future<List<Word>> words(int page) async {
    final w = window(page);
    return [
      for (final word in await _inner.words(page))
        if (w.contains(ui.Offset((word.left + word.right) / 2, (word.top + word.bottom) / 2)))
          _move(word, _shown(ui.Rect.fromLTRB(word.left, word.top, word.right, word.bottom), w), w),
    ];
  }

  Word _move(Word word, ui.Rect to, ui.Rect w) => Word(
    text: word.text,
    edges: word.edges..setAll(0, [for (final e in word.edges) (e - w.left) / w.width]),
    joins: word.joins,
    left: to.left,
    top: to.top,
    right: to.right,
    bottom: to.bottom,
  );

  @override
  Future<List<PageLink>> links(int page) async => [
    for (final l in await _inner.links(page))
      (area: _shown(l.area, window(page)), href: l.href),
  ];

  @override
  Future<List<OutlineItem>> outline() => _inner.outline();

  @override
  Future<bool> hasText() => _inner.hasText();

  @override
  void dispose() => _inner.dispose();
}
