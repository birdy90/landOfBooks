import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../core/native.dart';
import '../core/rust/page.dart';
import '../core/rust/store.dart' show Mark, MarkKind, Spread;
import '../ui/tokens.dart';
import 'page_source.dart';
import 'reader.dart';

part 'paged/base.dart';
part 'paged/layout.dart';
part 'paged/marks.dart';
part 'paged/navigation.dart';
part 'paged/painter.dart';
part 'paged/rendering.dart';
part 'paged/search.dart';
part 'paged/selection.dart';
part 'paged/strip.dart';
part 'paged/zoom.dart';

/// A page rendered at some pixel width.
typedef PageFace = ({int width, ui.Image image});

/// The part of a page on screen, sharp at the current zoom. [area] is in pixels of the
/// page at [width].
typedef PageDetail = ({int width, Rect area, ui.Image image});

/// A place between letters: which page, which word, before which letter.
typedef TextSpot = ({int page, int word, int letter});

/// The first and last words of the paragraph that has the word [at]. A page gives only
/// words and their places, so lines are told apart by their heights, and paragraphs by
/// a wider space, an indent, a change of size or a short last line. [page] gives the
/// proportions of the page.
(int, int) paragraphAround(List<Word> words, int at, Size page) {
  Rect box(Word w) => Rect.fromLTRB(
    w.left * page.width,
    w.top * page.height,
    w.right * page.width,
    w.bottom * page.height,
  );
  final lines = <({int first, int last, Rect area})>[];
  for (final (i, w) in words.indexed) {
    final r = box(w), line = lines.lastOrNull;
    if (line != null) {
      final a = line.area;
      final middle = r.center.dy;
      // A wide space on the same height is another column.
      if (middle > a.top && middle < a.bottom && r.left >= a.left && r.left - a.right < a.height * 3) {
        lines.last = (first: line.first, last: i, area: a.expandToInclude(r));
        continue;
      }
    }
    lines.add((first: i, last: i, area: r));
  }
  bool isBreak(int n) {
    final a = lines[n - 1].area, b = lines[n].area;
    final height = math.min(a.height, b.height);
    final gap = b.top - a.bottom;
    if (b.center.dy <= a.bottom - height / 2 || gap > height * .8) return true;
    if (b.right < a.left || b.left > a.right) return true;
    if ((a.height - b.height).abs() > height * .35) return true;
    // An indent, or the line before ended early.
    if (b.left - a.left > height * .8) return true;
    return b.right - a.right > height * 3 && RegExp(r'[.!?:…]["”»)]?$').hasMatch(words[lines[n - 1].last].text);
  }

  final line = lines.indexWhere((l) => at >= l.first && at <= l.last);
  var from = line, to = line;
  while (from > 0 && !isBreak(from)) {
    from--;
  }
  while (to + 1 < lines.length && !isBreak(to + 1)) {
    to++;
  }
  return (lines[from].first, lines[to].last);
}

/// PDF, DjVu and EPUB with fixed pages. A whole page is rendered at the exact pixels of
/// its box. When zoomed, that picture is stretched at once, and the visible part is
/// rendered again on top. When the book is scrolled, the pages are one under another in a
/// long strip.
/// Each subject is a file of `paged/`.
class PagedReader extends _PagedBase
    with _Geometry, _Strip, _Rendering, _Turning, _Zooming, _Selecting, _Searching, _Marking {
  PagedReader._(super.place, super.look, super.book);

  factory PagedReader(PageSource book, Place place, BookView look) {
    final page = place.chapter.clamp(0, book.sizes.length - 1);
    final offset = page == place.chapter ? place.offset : 0;
    return PagedReader._((chapter: page, offset: offset), look, book);
  }

  static const maxZoom = 8.0;

  Future<void>? _lookingForText;
  bool _hasText = false;

  /// False until text is found. The search starts when this is first asked for.
  bool get canReflow {
    _lookingForText ??= _book.hasText().then((found) {
      _hasText = found;
      if (found && !isGone) notifyListeners();
    }, onError: (_) {});
    return _hasText;
  }

  /// Two portrait pages side by side; square and wide pages one by one.
  @override
  Spread get defaultSpread => _usualAspect < .95 ? Spread.two : Spread.one;

  @override
  void onPagesChanged() {
    // The strip and the sheet have different places.
    visible = const [];
    _clearDetails();
    if (_view.isEmpty) return;
    if (isScroll) {
      // The strip has its own width. Pages side by side are fitted when they are put.
      if (_isFilling) look = look.copyWith(zoom: _zoomToFill(const []));
      _unroll();
    }
    _show();
  }

  @override
  String get status {
    final now = sheet;
    final pages = now.length > 1 ? '${now.first + 1}–${now.last + 1}' : '${now.first + 1}';
    final place = '$pages of ${sizes.length}';
    return zoom > 1 ? '$place  ·  ${(zoom * 100).round()}%' : place;
  }

  void _fit(Size view, double ratio) {
    if (view == _view && ratio == this.ratio) return;
    final old = _view;
    // Told by the window it filled until now.
    final filled = _isFilling || (!old.isEmpty && _fills(old));
    if (isScroll) {
      final top = old.isEmpty ? (page, _hidden) : _stripAt(_edge);
      // The side of the strip stays too, also for a book that was just opened.
      final side = old.isEmpty ? look.pan.dx.clamp(0.0, 1.0) : _spotIn(old).dx;
      _view = view;
      this.ratio = ratio;
      _isFilling = filled;
      _refill();
      if (zoom > 1) _origin = Offset(view.width / 2 - side * _column * zoom, _origin.dy);
      _hold(top, _edge);
      visible = _onStrip;
    } else if (!old.isEmpty && visible.isNotEmpty) {
      // Keep the middle of the view on the same spot of the page.
      final middle = _spotIn(old);
      _view = view;
      _isFilling = filled;
      _refill();
      final now = _sheetSize(visible);
      _origin = _clamp(view.center(Offset.zero) - middle.scale(now.width, now.height));
    }
    _view = view;
    this.ratio = ratio;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!isGone) _show();
    });
  }

  final cursor = ValueNotifier<MouseCursor>(MouseCursor.defer);

  @override
  Widget view(Palette palette, {ColorFilter? tint, bool onWallpaper = false}) => LayoutBuilder(
    builder: (context, box) {
      _fit(box.biggest, MediaQuery.devicePixelRatioOf(context));
      return ListenableBuilder(
        listenable: Listenable.merge([this, cursor]),
        builder: (context, child) => MouseRegion(
          cursor: isNoting ? SystemMouseCursors.precise : cursor.value,
          onHover: (e) => cursor.value = _linkAt(e.localPosition) != null
              ? SystemMouseCursors.click
              : _spotAt(e.localPosition, isOnText: true) == null
              ? MouseCursor.defer
              : SystemMouseCursors.text,
          child: child,
        ),
        child: ClipRect(
          child: CustomPaint(
            key: pageKey,
            size: box.biggest,
            painter: _PagePainter(this, palette, tint),
          ),
        ),
      );
    },
  );

  @override
  void dispose() {
    _settle?.cancel();
    if (_keeping?.isActive ?? false) _keep();
    cursor.dispose();
    _clearDetails();
    for (final f in faces.values) {
      f.image.dispose();
    }
    _book.dispose();
    super.dispose();
  }
}
