import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../core/rust/api/books.dart';
import '../core/rust/book.dart' show FontFile;
import '../core/rust/epub.dart' show Target;
import '../core/rust/fixed.dart';
import '../core/rust/page.dart';
import '../ui/tokens.dart';
import 'flow_layout.dart';
import 'page_source.dart';

/// EPUB with pages of a fixed size: picture books, comics, textbooks. Rust finds the place
/// of every part, and Flutter sets the text and draws the page at any size.
class FixedPages extends PageSource {
  FixedPages(this._book, this.sizes, this._loadFonts, this._fonts);
  final FlowBook _book;
  @override
  final List<PageSize> sizes;
  final Future<void> Function(List<FontFile> fonts) _loadFonts;

  /// Before the names of the book's fonts.
  final String _fonts;

  /// Pages that were set last, the newest at the end.
  final _ready = <int, Future<_SetPage>>{};
  static const _kept = 4;

  Future<_SetPage> _page(int index) {
    final known = _ready.remove(index);
    final page = _ready[index] = known ?? _set(index);
    if (_ready.length > _kept) {
      _ready.remove(_ready.keys.first)!.then((p) => p.dispose(), onError: (_) {});
    }
    return page;
  }

  Future<_SetPage> _set(int index) async {
    final page = await _book.fixedPage(index: index);
    await _loadFonts(page.fonts);
    final parts = [for (final p in page.parts) _SetPart(p, page, _fonts)];
    final images = <String, ui.Image>{};
    for (final p in parts) {
      for (final (src, width, height) in p.pictures) {
        if (images.containsKey(src)) continue;
        // Larger ones would not be seen any better.
        final by = math.min(1, 4096 / math.max(width, height));
        try {
          images[src] = toImage(
            await _book.picture(
              chapter: index,
              src: src,
              width: (width * by).round(),
              height: (height * by).round(),
            ),
          );
        } catch (_) {
          // The rest of the page is still worth showing.
        }
      }
    }
    return _SetPage(page, parts, images);
  }

  @override
  Future<ui.Image> render(int page, int width) => _draw(page, width, null);
  @override
  Future<ui.Image> renderPart(int page, int width, Part area) => _draw(page, width, area);

  Future<ui.Image> _draw(int index, int width, Part? area) async {
    final page = await _page(index);
    final by = width / page.page.width;
    final height = (page.page.height * by).round();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    if (area != null) canvas.translate(-area.x.toDouble(), -area.y.toDouble());
    canvas.scale(by);
    page.paint(canvas);
    final picture = recorder.endRecording();
    try {
      return await picture.toImage(area?.width ?? width, area?.height ?? math.max(height, 1));
    } finally {
      picture.dispose();
    }
  }

  @override
  Future<List<Word>> words(int page) async => (await _page(page)).words;

  @override
  Future<List<PageLink>> links(int page) async => (await _page(page)).links;
  @override
  Target? target(int page, String href) => _book.target(chapter: page, href: href);

  @override
  Future<List<OutlineItem>> outline() async {
    final info = await _book.info();
    return [for (final t in info.toc) OutlineItem(title: t.title, depth: t.depth, page: t.chapter)];
  }

  @override
  void dispose() {
    for (final p in _ready.values) {
      p.then((p) => p.dispose(), onError: (_) {});
    }
    _ready.clear();
    _book.dispose();
  }
}

class _SetPage {
  _SetPage(this.page, this.parts, this.images);
  final FixedPage page;
  final List<_SetPart> parts;
  final Map<String, ui.Image> images;

  late final List<Word> words = [for (final p in parts) ...p.wordsOn(page)];

  late final List<PageLink> links = [for (final p in parts) ...p.linksOn(page)];

  void paint(Canvas canvas) {
    final all = Rect.fromLTWH(0, 0, page.width, page.height);
    canvas.clipRect(all);
    canvas.drawRect(all, Paint()..color = Palette.light.page);
    for (final p in parts) {
      canvas.save();
      canvas.transform(p.matrix);
      p.paint(canvas, images);
      canvas.restore();
    }
  }

  void dispose() {
    for (final p in parts) {
      p.layout?.dispose();
    }
    for (final i in images.values) {
      i.dispose();
    }
  }
}

class _SetPart {
  _SetPart(this.part, FixedPage page, String fonts) {
    final content = part.content;
    if (content == null) return;
    final width = part.width;
    layout = FlowLayout(
      content,
      FlowStyle(
        // Text without a width goes on in one line.
        size: Size(width == null ? page.width * 4 : width + .5, page.height),
        palette: Palette.light,
        fontSize: _em,
        bookFonts: fonts,
        isEndless: true,
        isExact: true,
      ),
    );
    var right = 0.0;
    if (part.fromRight) {
      right = [
        for (final b in layout!.blocks)
          for (final l in b.lines) b.left + l.left + l.width,
      ].fold(0.0, math.max);
    }
    _shift = Offset(-right, part.fromBottom ? -layout!.height : 0);
  }

  /// A rem in CSS pixels, which is what the page is measured in.
  static const _em = 16.0;

  final FixedPart part;
  FlowLayout? layout;
  Offset _shift = Offset.zero;

  late final Float64List matrix = () {
    final [a, b, c, d, e, f] = part.matrix;
    return Float64List.fromList([a, b, 0, 0, c, d, 0, 0, 0, 0, 1, 0, e, f, 0, 1]);
  }();

  /// Pictures with their own sizes.
  Iterable<(String, int, int)> get pictures sync* {
    if (part.image case final src?) yield (src, part.imageWidth, part.imageHeight);
    for (final s in layout?.pages.first.slices ?? const <Slice>[]) {
      for (final (src, rect) in s.pictures) {
        final b = s.block.block;
        final isBlock = b.image == src && b.imageWidth > 0;
        yield isBlock
            ? (src, b.imageWidth, b.imageHeight)
            : (src, (rect.width * 3).ceil(), (rect.height * 3).ceil());
      }
    }
  }

  void paint(Canvas canvas, Map<String, ui.Image> images) {
    void picture(String src, Rect to) {
      final image = images[src];
      if (image == null) return;
      final all = Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble());
      canvas.drawImageRect(image, all, to, Paint()..filterQuality = FilterQuality.medium);
    }

    final size = Size(part.width ?? 0, part.height ?? 0);
    if (part.style case final style?) {
      final box = (style: style, rect: Offset.zero & size, isCutAbove: false, isCutBelow: false);
      paintBox(canvas, box, Palette.light, _em);
    }
    if (part.image case final src?) picture(src, Offset.zero & size);
    final page = layout?.pages.first;
    if (page == null) return;
    canvas.translate(_shift.dx, _shift.dy);
    for (final b in page.boxes) {
      paintBox(canvas, b, Palette.light, _em);
    }
    for (final s in page.slices) {
      for (final (src, rect) in s.pictures) {
        picture(src, rect);
      }
      s.paint(canvas, const {}, 1, layout!.style);
    }
  }

  Iterable<PageLink> linksOn(FixedPage page) sync* {
    final [a, b, c, d, e, f] = part.matrix;
    Rect place(Rect r) {
      final corners = [r.topLeft, r.topRight, r.bottomLeft, r.bottomRight].map(
        (p) =>
            Offset((a * p.dx + c * p.dy + e) / page.width, (b * p.dx + d * p.dy + f) / page.height),
      );
      return corners.fold(
        corners.first & Size.zero,
        (all, p) => all.expandToInclude(p & Size.zero),
      );
    }

    if (part.href case final href?) {
      final size = Size(part.width ?? 0, part.height ?? 0);
      if (!size.isEmpty) yield (area: place(Offset.zero & size), href: href);
    }
    for (final s in layout?.pages.first.slices ?? const <Slice>[]) {
      final p = s.block.painter;
      if (p == null) continue;
      var at = s.block.hasIndent ? 1 : 0;
      for (final piece in s.block.pieces) {
        final end = at + piece.length;
        if (piece.run.href case final href?) {
          final boxes = p.getBoxesForSelection(TextSelection(baseOffset: at, extentOffset: end));
          for (final box in boxes) {
            yield (area: place(box.toRect().shift(s.origin + _shift).inflate(2)), href: href);
          }
        }
        at = end;
      }
    }
  }

  /// Words with their places as shares of the page.
  Iterable<Word> wordsOn(FixedPage page) sync* {
    final [a, b, c, d, e, f] = part.matrix;
    Offset place(double x, double y) {
      x += _shift.dx;
      y += _shift.dy;
      return Offset((a * x + c * y + e) / page.width, (b * x + d * y + f) / page.height);
    }

    for (final s in layout?.pages.first.slices ?? const <Slice>[]) {
      final p = s.block.painter;
      if (p == null) continue;
      final text = p.plainText;
      for (final m in RegExp(r'[^\s\uFFFC]+').allMatches(text)) {
        final boxes = p.getBoxesForSelection(
          TextSelection(baseOffset: m.start, extentOffset: m.end),
        );
        if (boxes.isEmpty) continue;
        final first = boxes.first.toRect().shift(s.origin);
        final (start, end) = (place(first.left, first.top), place(first.right, first.bottom));
        yield Word(
          text: m[0]!,
          edges: Float32List.fromList([
            for (var i = m.start; i < m.end; i++)
              place(
                p.getOffsetForCaret(TextPosition(offset: i), Rect.zero).dx + s.origin.dx,
                first.top,
              ).dx,
          ]),
          joins: false,
          left: math.min(start.dx, end.dx),
          top: math.min(start.dy, end.dy),
          right: math.max(start.dx, end.dx),
          bottom: math.max(start.dy, end.dy),
        );
      }
    }
  }
}
