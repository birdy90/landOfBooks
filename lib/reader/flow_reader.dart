import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../core/rust/api/books.dart';
import '../core/rust/book.dart' as rust;
import '../core/rust/epub.dart' show Target, TocItem;
import '../core/rust/store.dart' show Book, Mark, MarkKind, Spread;
import '../core/native.dart';
import '../ui/tokens.dart';
import 'flow_layout.dart';
import 'page_counter.dart';
import 'page_source.dart' show toImage;
import 'reader.dart';

part 'flow/base.dart';
part 'flow/counting.dart';
part 'flow/layout.dart';
part 'flow/links.dart';
part 'flow/loading.dart';
part 'flow/marks.dart';
part 'flow/pages.dart';
part 'flow/painter.dart';
part 'flow/part.dart';
part 'flow/reflow.dart';
part 'flow/scrolling.dart';
part 'flow/search.dart';
part 'flow/selection.dart';

/// EPUB and FB2. One chapter is split into pages, or several are one under another when
/// the book is scrolled.
/// Each subject is a file of `flow/`.
class FlowReader extends _FlowBase
    with
        _Sheets,
        _Counting,
        _Selecting,
        _Loading,
        _Scrolling,
        _Arranging,
        _Links,
        _Searching,
        _Marking {
  FlowReader._(
    super.place,
    super.look,
    super.book,
    super.chapters,
    super.toc,
    super.options,
    super.isCyrillic,
    super.counts,
    super.fonts,
  );

  static Future<FlowReader> open(
    Book entry,
    FlowBook book,
    Place place,
    BookView look,
    ReadingOptions options,
    CountStore counts, {
    bool isReflow = false,
  }) async {
    final (info, _) = await (book.info(), options.typeface.load()).wait;
    final isCyrillic = _cyrillic.hasMatch('${entry.title}${entry.author}');
    // For reflowed text the place that is stored is a page of the original.
    final target = isReflow ? book.target(chapter: 0, href: 'page-${place.chapter}') : null;
    final reader = (isReflow ? ReflowReader._ : FlowReader._)(
      target == null ? place : (chapter: target.chapter ?? 0, offset: 0),
      look,
      book,
      info.chapters,
      info.toc,
      options,
      isCyrillic,
      counts,
      fontsOf(entry),
    );
    if (look.pan.dx == _spotKey(place)) reader._shift = look.pan.dy;
    if (target == null) {
      await reader._load(place.chapter.clamp(0, info.chapters - 1), offset: place.offset);
    } else {
      reader._arriving = (l) => l.startOf(target.fragment);
      await reader._load(target.chapter ?? 0);
    }
    unawaited(
      book.weights().then((w) {
        if (reader.isGone) return;
        reader._weights = w;
        reader.notifyListeners();
      }),
    );
    return reader;
  }

  static final _loadedFonts = <String, Future<void>>{};

  /// Goes before the names of a book's fonts.
  static String fontsOf(Book entry) => 'book${entry.id}/';

  static Future<void> loadFonts(FlowBook book, List<rust.FontFile> fonts, String prefix) =>
      Future.wait([
        for (final f in fonts)
          _loadedFonts['$prefix${f.path}'] ??= () async {
            try {
              final bytes = await book.font(path: f.path);
              await ui.loadFontFromList(bytes, fontFamily: '$prefix${f.family}');
            } catch (_) {
              // The text is set in the reader's typeface.
            }
          }(),
      ]);

  @override
  double get progress {
    final all = _weights, length = layout?.length ?? 0;
    if (all == null || length == 0) return _chapters == 0 ? 0 : chapter / _chapters;
    if (_isAtEnd) return 1;
    final total = all.fold(0, (a, b) => a + b);
    final before = all.take(chapter).fold(0, (a, b) => a + b);
    return total == 0 ? 0 : (before + all[chapter] * place.offset / length) / total;
  }

  bool get _isAtEnd {
    if (!isScroll) return chapter == _chapters - 1 && sheet.last == layout!.pages.length - 1;
    final last = _parts.last;
    return last.index == _chapters - 1 && last.bottom <= _view.height + 1;
  }

  @override
  String get status {
    if (layout == null || pageCount == 0) return '';
    final first = globalPage + 1, last = isScroll ? first : first + sheet.length - 1;
    final left = isScroll
        ? _pages[chapter] - 1 - _scrolledPage
        : layout!.pages.length - 1 - sheet.last;
    return [
      '${first == last ? first : '$first–$last'} of ${isCounted ? '' : '~'}$pageCount',
      switch (left) {
        0 => 'last page of chapter',
        1 => '1 page left in chapter',
        _ => '$left pages left in chapter',
      },
    ].join('  ·  ');
  }

  Future<void> goTo(Place to) => _load(to.chapter, offset: to.offset, isMove: true);

  @override
  void backTo(Place to) => goTo(to);

  @override
  Future<void> rewind() => goTo((chapter: 0, offset: 0));

  Future<void> setOptions(ReadingOptions options) async {
    final old = _options;
    _options = options;
    await options.typeface.load();
    if (isGone || _options != options) return;
    if (options.bookStyles != old.bookStyles || options.hyphens != old.hyphens) {
      await _load(chapter, offset: place.offset, isNew: true);
    } else if (!_view.isEmpty) {
      _arrange();
      _loadPictures();
      notifyListeners();
    }
  }

  final _isOverLink = ValueNotifier(false);

  @override
  Widget view(Palette palette, {ColorFilter? tint, bool onWallpaper = false}) => LayoutBuilder(
    builder: (context, box) {
      _fit(box.biggest, palette, MediaQuery.devicePixelRatioOf(context));
      return ListenableBuilder(
        listenable: Listenable.merge([this, _isOverLink]),
        builder: (context, child) => MouseRegion(
          cursor: isNoting
              ? SystemMouseCursors.precise
              : _isOverLink.value
              ? SystemMouseCursors.click
              : SystemMouseCursors.text,
          onHover: (e) => _isOverLink.value = _linkAt(e.localPosition) != null,
          child: child,
        ),
        child: ClipRect(
          child: CustomPaint(
            key: pageKey,
            size: box.biggest,
            painter: _FlowPainter(this, palette, onWallpaper),
          ),
        ),
      );
    },
  );

  @override
  void dispose() {
    _countSoon?.cancel();
    _counter?.cancel();
    _keep(const []);
    _isOverLink.dispose();
    _book.dispose();
    super.dispose();
  }
}
