import 'dart:math' as math;

import 'package:flutter/painting.dart';

import '../core/rust/book.dart' as book;
import 'flow_layout.dart';
import 'typefaces.dart';

/// Something that floats and is still beside the text.
typedef _Float = ({bool onLeft, double edge, double bottom});

/// A run, or a part of it, as it goes into the paragraph.
class Piece {
  const Piece(this.run, this.text, {this.isInlay = false});
  final book.Run run;

  /// Text of the book. An inlay takes one place in the painted text whatever its length.
  final String text;

  /// Painted separately: raised or lowered text, or a picture.
  final bool isInlay;
  int get length => isInlay ? 1 : text.length;
}

/// Sets blocks one under another, as if the page had no end. Tables and floating parts
/// are set by builders of their own and kept together as a [Group].
class FlowBuilder {
  FlowBuilder(this.style, book.Chapter chapter)
    : _boxes = chapter.boxes,
      _x = 0,
      _width = style.size.width,
      _outer = const [],
      _isMain = true,
      _ownBody = style.typeface == Typeface.original ? null : _bodyFamily(chapter.blocks);

  FlowBuilder._inside(FlowBuilder parent, this._x, this._width, this._outer)
    : style = parent.style,
      _boxes = parent._boxes,
      _isMain = false,
      _ownBody = parent._ownBody;

  final FlowStyle style;
  final List<book.BookBox> _boxes;
  final double _x;
  final double _width;

  /// Boxes around everything in this builder.
  final List<LaidBox> _outer;
  final bool _isMain;

  /// The book's font for the main text, when the reader has chosen another one.
  final String? _ownBody;

  final blocks = <LaidBlock>[];
  double _y = 0;
  final _floats = <_Float>[];
  final _open = <int, LaidBox>{};
  (book.Block, double)? _initial;

  double get _em => style.fontSize;
  double _len(book.Len l) => l.rem * _em + l.pct * _width;

  /// The family with the most letters.
  static String? _bodyFamily(List<book.Block> blocks) {
    final count = <String?, int>{};
    for (final b in blocks) {
      for (final r in b.runs) {
        count[r.familyName] = (count[r.familyName] ?? 0) + r.text.length;
      }
    }
    if (count.isEmpty) return null;
    return count.entries.reduce((a, b) => b.value > a.value ? b : a).key;
  }

  FlowLayout finish() {
    _dropInitial();
    return FlowLayout.from(blocks, style);
  }

  void add(book.Block b) {
    if (_initial != null && b.kind != book.BlockKind.text) _dropInitial();
    var gap = b.spaceBefore * _em;
    if (b.clear) gap = math.max(gap, _below - _y);
    _floats.removeWhere((f) => f.bottom <= _y + gap + 1);
    switch (b.kind) {
      case book.BlockKind.text:
        _text(b, gap);
      case book.BlockKind.float:
        _float(b, gap);
      case book.BlockKind.table:
        _table(b, _cleared(gap));
      case book.BlockKind.image || book.BlockKind.rule:
        gap = _cleared(gap);
        final (left, width) = _column(b);
        final laid = LaidBlock(b, left: _x + left, width: width);
        if (b.kind == book.BlockKind.image) laid.imageSize = _imageSize(b, width);
        _put(b, laid, gap);
    }
  }

  double get _below => _floats.fold(_y, (y, f) => math.max(y, f.bottom));

  double _cleared(double gap) {
    final to = math.max(gap, _below - _y);
    _floats.clear();
    return to;
  }

  /// Left edge and width of a block. Deep nesting must leave room for words, and an
  /// outdent must stay inside the page's margin.
  (double, double) _column(book.Block b) {
    var left = math.max(_len(b.left), _isMain ? -1.5 * _em : 0.0);
    var right = math.max(_len(b.right), 0.0);
    final least = math.min(9 * _em, _width);
    final extra = least - (_width - left - right);
    if (extra > 0) {
      final fromRight = math.min(extra, right);
      right -= fromRight;
      left = math.max(left - (extra - fromRight), 0);
    }
    return (left, _width - left - right);
  }

  /// Boxes around a block, with their edges in place.
  List<LaidBox> _boxesOf(book.Block b) => [
    ..._outer,
    for (final part in b.boxes)
      _open[part.id] ??= () {
        final box = _boxes[part.id];
        return LaidBox(
          box.style,
          left: _x + math.max(_len(box.left), _isMain ? -1.5 * _em : 0),
          right: _x + _width - math.max(_len(box.right), 0),
          bottom: box.bottom * _em,
        );
      }(),
  ];

  Color? _ground(List<LaidBox> boxes) {
    for (final b in boxes.reversed) {
      if (b.style.background case final c?) return style.palette.ground(c);
    }
    return null;
  }

  void _put(book.Block b, LaidBlock laid, double gap, {bool isFirst = true}) {
    laid
      ..before = gap
      ..y = _y + gap
      ..keepWithNext = b.keepWithNext
      ..keepTogether = b.keepTogether;
    laid.boxes = _boxesOf(b);
    if (isFirst) _begin(b, laid);
    for (final box in laid.boxes) {
      box.last = laid;
    }
    blocks.add(laid);
    _y = laid.y + laid.height;
  }

  /// What only the first part of a block has.
  void _begin(book.Block b, LaidBlock laid) {
    laid.breakBefore = b.pageBreakBefore;
    laid.anchors.addAll(b.anchors);
    for (final part in b.boxes) {
      if (!part.isFirst) continue;
      final box = _open[part.id]!;
      box
        ..first = laid
        ..top = part.top * _em;
      laid.inside = math.max(laid.inside, box.top);
    }
  }

  // Text

  List<Piece> _pieces(book.Block b) => [
    for (final r in b.runs)
      if (r.image != null)
        Piece(r, '', isInlay: true)
      else if (r.shift == 0)
        Piece(r, r.text)
      else
        // Word by word, so that long raised text can still wrap.
        for (final m in RegExp(r'\s+|\S+').allMatches(r.text))
          Piece(r, m[0]!, isInlay: m[0]!.trim().isNotEmpty),
  ];

  void _text(book.Block b, double gap) {
    final boxes = _boxesOf(b), ground = _ground(boxes);
    final initial = _setInitial(b, gap, ground);
    if (initial) gap = 0;
    final (left, width) = _column(b);
    final indent = _len(b.indent);
    var rest = _pieces(b), before = gap, isFirst = true;
    while (true) {
      final top = _y + before;
      var from = left, to = left + width, until = double.infinity;
      for (final f in _floats) {
        if (f.bottom <= top + 1) continue;
        f.onLeft ? from = math.max(from, f.edge) : to = math.min(to, f.edge);
        until = math.min(until, f.bottom);
      }
      if (until.isFinite && to - from < 7 * _em) {
        before = until - _y;
        _floats.removeWhere((f) => f.bottom <= until + 1);
        continue;
      }
      // A hanging first line is wider than the others, so it is set by itself.
      final hang = isFirst && indent < 0
          ? math.max(indent, -from - (_isMain ? 1.5 * _em : 0))
          : 0.0;
      from += hang;
      LaidBlock set(List<Piece> pieces) => _paragraph(
        b,
        pieces,
        left: _x + from,
        width: to - from,
        indent: isFirst && indent > 0 ? indent : 0,
        ground: ground,
      );
      var laid = set(rest);
      final lines = laid.lines;
      var fit = lines.length;
      if (hang < 0) fit = math.min(fit, 1);
      if (until.isFinite) {
        var n = 0;
        while (n < fit && top + laid.lineTop(n) - laid.lineTop(0) < until - lines[n].height * .3) {
          n++;
        }
        fit = math.max(n, 1);
      }
      var next = const <Piece>[];
      if (fit < lines.length) {
        final skip = isFirst && indent > 0 ? 1 : 0;
        final (head, tail) = _cut(rest, laid.lineStart(fit) - skip);
        if (tail.isNotEmpty && head.isNotEmpty) {
          laid.dispose();
          // The line break itself would add an empty line, and the hyphen of a word
          // that goes on in the next part has to be put by hand.
          final last = head.last;
          final end = last.isInlay || last.text.isEmpty ? '' : last.text[last.text.length - 1];
          if (end == '\n' || end == softHyphen) {
            final text = last.text.substring(0, last.text.length - 1);
            head[head.length - 1] = Piece(last.run, end == '\n' ? text : '$text-');
          }
          laid = set(head)
            ..glue = end == '\n' ? '\n' : ''
            ..hasOwnHyphen = end == softHyphen;
          next = tail;
        }
      }
      if (isFirst) {
        laid.isJoined = initial;
        if (b.marker case final m? when m.isNotEmpty) {
          laid.marker = TextPainter(
            text: TextSpan(text: m, style: _styleOf(b.runs.first, b.lineHeight, ground)),
            textDirection: TextDirection.ltr,
          )..layout();
        }
      } else {
        laid
          ..isJoined = true
          ..isContinued = true;
      }
      _put(b, laid, before, isFirst: isFirst);
      if (next.isEmpty) return;
      rest = next;
      before = 0;
      isFirst = false;
    }
  }

  static (List<Piece>, List<Piece>) _cut(List<Piece> all, int at) {
    final head = <Piece>[], tail = <Piece>[];
    var from = 0;
    for (final p in all) {
      final n = at - from;
      if (n >= p.length) {
        head.add(p);
      } else if (n <= 0) {
        tail.add(p);
      } else {
        head.add(Piece(p.run, p.text.substring(0, n)));
        tail.add(Piece(p.run, p.text.substring(n)));
      }
      from += p.length;
    }
    return (head, tail);
  }

  TextStyle _styleOf(book.Run r, double? lineHeight, Color? ground) =>
      style.textStyle(r, lineHeight, ground, isBody: r.familyName == _ownBody);

  LaidBlock _paragraph(
    book.Block b,
    List<Piece> pieces, {
    required double left,
    required double width,
    required double indent,
    required Color? ground,
  }) {
    final spans = <InlineSpan>[];
    final holes = <PlaceholderDimensions>[];
    final inlays = <Inlay>[];
    void hole(Size size, [PlaceholderAlignment alignment = PlaceholderAlignment.bottom]) {
      spans.add(const WidgetSpanPlaceholder());
      holes.add(
        PlaceholderDimensions(
          size: size,
          alignment: alignment,
          baseline: TextBaseline.alphabetic,
          baselineOffset: size.height,
        ),
      );
    }

    if (indent > 0) hole(Size(math.min(indent, width / 2), 0));
    for (final p in pieces) {
      final text = _styleOf(p.run, b.lineHeight, ground);
      if (!p.isInlay) {
        spans.add(TextSpan(text: p.text, style: text));
      } else if (p.run.image case final src?) {
        var size = Size(p.run.imageWidth, p.run.imageHeight) * _em;
        if (size.width > width) size = size * (width / size.width);
        inlays.add(Inlay.picture(src, size));
        hole(size, PlaceholderAlignment.middle);
      } else {
        final painter = TextPainter(
          text: TextSpan(text: p.text, style: text.copyWith(height: 1)),
          textDirection: TextDirection.ltr,
        )..layout();
        inlays.add(Inlay.text(painter, p.run.shift * _em));
        hole(Size(painter.width, 0));
      }
    }
    final painter = TextPainter(
      text: TextSpan(children: spans),
      textDirection: TextDirection.ltr,
      textAlign: switch (b.align) {
        book.Align.center => TextAlign.center,
        book.Align.right => TextAlign.right,
        // The reader's choice stands over the book's. Headings stay as they are.
        book.Align.left || book.Align.justify =>
          style.justify && !b.keepWithNext ? TextAlign.justify : TextAlign.left,
      },
    );
    if (holes.isNotEmpty) painter.setPlaceholderDimensions(holes);
    // Flutter paints the hyphen of a broken word past the measured line, so keep room
    // for it.
    final hyphenated = pieces.any((p) => p.text.contains(softHyphen));
    final room = hyphenated ? hyphenWidth(_styleOf(pieces.first.run, null, null)) : 0.0;
    final set = width.isFinite ? math.max(width - room, 1.0) : width;
    painter.layout(minWidth: width.isFinite ? set : 0, maxWidth: set);
    return LaidBlock(
      b,
      left: left,
      width: width,
      painter: painter,
      pieces: pieces,
      inlays: inlays,
      hasIndent: indent > 0,
    );
  }

  // Pictures

  /// Pictures keep their natural size, one pixel to a point, unless the book asks for
  /// another. A low resolution picture is never blown up far beyond it.
  Size _imageSize(book.Block b, double width) {
    if (b.imageWidth == 0 || b.imageHeight == 0) return Size.zero;
    final natural = Size(b.imageWidth.toDouble(), b.imageHeight.toDouble());
    final asked = switch (b.imageCssWidth) {
      final w? => w.rem * 16 + w.pct * width,
      null => natural.width,
    };
    final wanted = asked > 0 ? math.min(asked, natural.width * 1.5) : natural.width;
    final scale = [
      wanted / natural.width,
      width / natural.width,
      style.size.height / natural.height,
    ].reduce(math.min);
    return natural * scale;
  }

  // Parts set by themselves

  /// Smallest and natural width of some blocks.
  (double, double) _measure(List<book.Block> all) {
    var least = 0.0, best = 0.0;
    for (final b in all) {
      final sides = math.max(0, b.left.rem * _em) + math.max(0, b.right.rem * _em);
      switch (b.kind) {
        case book.BlockKind.text:
          final laid = _paragraph(
            b,
            _pieces(b),
            left: 0,
            width: double.infinity,
            indent: math.max(0, _len(b.indent)),
            ground: null,
          );
          final marker = b.marker == null ? 0.0 : _em;
          // A little more, or rounding breaks the last word off.
          least = math.max(least, laid.painter!.minIntrinsicWidth + sides + marker + 1);
          best = math.max(best, laid.painter!.maxIntrinsicWidth + sides + marker + 1);
          if (b.runs.any((r) => r.text.contains(softHyphen))) best += .4 * _em;
          laid.dispose();
        case book.BlockKind.image:
          final size = _imageSize(b, _width);
          least = math.max(least, math.min(size.width, 3 * _em));
          best = math.max(best, size.width + sides);
        case book.BlockKind.table || book.BlockKind.float:
          final (l, m) = b.kind == book.BlockKind.float
              ? _measure(b.float!.cell.blocks)
              : (8 * _em, _width);
          least = math.max(least, l);
          best = math.max(best, m);
        case book.BlockKind.rule:
      }
    }
    return (least, best);
  }

  FlowBuilder _inside(book.Cell cell, double x, double width, List<LaidBox> outer) {
    final inner = FlowBuilder._inside(
      this,
      x + cell.padLeft * _em,
      math.max(width - (cell.padLeft + cell.padRight) * _em, _em),
      outer,
    );
    cell.blocks.forEach(inner.add);
    inner._dropInitial();
    return inner;
  }

  double _heightOf(book.Cell cell, FlowBuilder inner) =>
      inner._below + (cell.padTop + cell.padBottom) * _em;

  /// Moves blocks of an inner builder here as a part of [group].
  void _take(FlowBuilder inner, Group group, double top) {
    final moved = <LaidBox>{};
    for (final l in inner.blocks) {
      l
        ..y += top
        ..group = group;
      for (final box in l.boxes) {
        if (box.fixed != null &&
            !_outer.contains(box) &&
            moved.add(box) &&
            !group.boxes.contains(box)) {
          box.fixed = box.fixed!.translate(0, top);
        }
      }
      group.blocks.add(l);
    }
  }

  void _putGroup(book.Block b, Group group, double gap) {
    final first = group.blocks.first;
    first.before = gap;
    _begin(b, first);
    for (final l in group.blocks) {
      for (final box in l.boxes) {
        if (box.fixed == null) box.last = l;
      }
    }
    first.keepWithNext = group.keepWithNext;
    blocks.addAll(group.blocks);
  }

  void _float(book.Block b, double gap) {
    final f = b.float!, cell = f.cell;
    if (f.isInitial && cell.blocks.length == 1 && cell.blocks.single.runs.length == 1) {
      _dropInitial();
      _initial = (b, gap);
      return;
    }
    final (left, room) = _column(b);
    final pads = (cell.padLeft + cell.padRight) * _em;
    final asked = cell.width == null
        ? math.min(_measure(cell.blocks).$2 + pads, room * .5)
        : _len(cell.width!) + pads;
    final width = math.min(asked, room);
    final isWide = width > room * .72 || room - width < 8 * _em;
    if (!isWide) {
      // Below another one on the same side.
      for (final o in _floats.where((o) => o.onLeft == f.onLeft)) {
        gap = math.max(gap, o.bottom - _y);
      }
    } else {
      gap = _cleared(gap);
    }
    final top = _y + gap;
    final x = isWide
        ? left + (room - width) / 2
        : f.onLeft
        ? left + f.marginLeft * _em
        : left + room - width - f.marginRight * _em;
    final boxes = _boxesOf(b);
    final own = cell.style == null ? null : LaidBox(cell.style!);
    final inner = _inside(cell, _x + x, width, [...boxes, ?own]);
    final height = _heightOf(cell, inner);
    if (height > style.size.height * .9 || inner.blocks.isEmpty) {
      // Too tall to stay whole.
      _spill(cell.blocks, inner, gap, b);
      return;
    }
    final above = f.marginTop * _em;
    own?.fixed = Rect.fromLTWH(_x + x, top + above, width, height);
    final group = Group(top, above + height, isWide ? above + height + f.marginBottom * _em : 0);
    if (own != null) group.boxes.add(own);
    _take(inner, group, top + above + cell.padTop * _em);
    _putGroup(b, group, gap);
    _y = top + group.advance;
    if (isWide) return;
    final space = math.max((f.onLeft ? f.marginRight : f.marginLeft) * _em, .8 * _em);
    _floats.add((
      onLeft: f.onLeft,
      edge: f.onLeft ? x + width + space : x - space,
      bottom: top + above + height + math.max(f.marginBottom, .2) * _em,
    ));
  }

  /// Sets the inside of something as ordinary blocks, so that no text is lost.
  void _spill(List<book.Block> all, FlowBuilder? inner, double gap, book.Block b) {
    for (final l in inner?.blocks ?? const <LaidBlock>[]) {
      l.dispose();
    }
    final from = blocks.length;
    _y += gap;
    all.forEach(add);
    _dropInitial();
    if (blocks.length > from) {
      blocks[from].before += gap;
      _begin2(b, blocks[from]);
    }
  }

  void _begin2(book.Block b, LaidBlock laid) {
    _boxesOf(b);
    _begin(b, laid);
  }

  // A big first letter

  /// Sets the waiting first letter so that it stands on a line of the text beside it and
  /// is as tall as the lines from the first one. True if there was one.
  bool _setInitial(book.Block next, double gap, Color? ground) {
    final waiting = _initial;
    if (waiting == null || next.runs.isEmpty) return false;
    _initial = null;
    final (b, above) = waiting;
    const capHeight = .7;
    final letter = b.float!.cell.blocks.single.runs.single;
    final body = next.runs.first;
    final probe = TextPainter(
      text: TextSpan(text: 'x', style: _styleOf(body, next.lineHeight, null)),
      textDirection: TextDirection.ltr,
    )..layout();
    final line = probe.height;
    final base = probe.computeDistanceToActualBaseline(TextBaseline.alphabetic);
    probe.dispose();
    final bodySize = body.size * _em;
    final lines = math.max(2, (1 + capHeight * (letter.size * _em - bodySize) / line).round());
    final size = ((lines - 1) * line + capHeight * bodySize) / capHeight;
    final painter = TextPainter(
      text: TextSpan(
        text: letter.text.trim(),
        style: _styleOf(letter, null, ground).copyWith(fontSize: size, height: 1),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final top = _y + above + gap;
    final (left, _) = _column(next);
    final dy =
        base +
        (lines - 1) * line -
        painter.computeDistanceToActualBaseline(TextBaseline.alphabetic);
    final laid = LaidBlock(
      b.float!.cell.blocks.single,
      left: _x + left,
      width: painter.width,
      painter: painter,
      pieces: [Piece(letter, letter.text.trim())],
    )..y = top + dy;
    laid.boxes = _boxesOf(b);
    final group = Group(top, lines * line, 0);
    laid.group = group;
    group.blocks.add(laid);
    _putGroup(b, group, above + gap);
    _y = top;
    _floats.add((
      onLeft: true,
      edge: left + painter.width + math.max(b.float!.marginRight * _em, .12 * size),
      bottom: top + lines * line,
    ));
    return true;
  }

  /// A first letter with no text after it is ordinary text.
  void _dropInitial() {
    final waiting = _initial;
    if (waiting == null) return;
    _initial = null;
    _spill(waiting.$1.float!.cell.blocks, null, waiting.$2, waiting.$1);
  }

  // Tables

  void _table(book.Block b, double gap) {
    final t = b.table!, n = t.columns;
    final (left, room) = _column(b);
    final space = t.spacing * _em;
    final least = List.filled(n, 0.0), best = List.filled(n, 0.0);
    for (final wide in [false, true]) {
      for (final cell in t.rows.expand((r) => r.cells).where((c) => (c.colspan > 1) == wide)) {
        final pads = (cell.padLeft + cell.padRight) * _em;
        var (l, m) = _measure(cell.blocks);
        l += pads;
        m += pads;
        if (cell.width case final w?) m = math.max(l, w.rem * _em + w.pct * room + pads);
        final from = cell.column, to = math.min(from + cell.colspan, n);
        final share = to - from;
        double sum(List<double> of) => of.sublist(from, to).fold(0, (a, b) => a + b);
        final moreL = math.max(0, l - sum(least)) / share,
            moreM = math.max(0, m - sum(best)) / share;
        for (var c = from; c < to; c++) {
          least[c] += moreL;
          best[c] = math.max(best[c] + moreM, least[c]);
        }
      }
    }
    double sum(List<double> of) => of.fold(0, (a, b) => a + b);
    final free = room - space * (n + 1);
    if (sum(least) > free) return _spillRows(b, t.rows, gap);

    final asked = t.width == null ? null : _len(t.width!) - space * (n + 1);
    final target = math.min(free, math.max(asked ?? sum(best), sum(least)));
    final widths = List.of(best);
    if (sum(best) <= target) {
      final by = sum(best) == 0 ? 1 : target / sum(best);
      for (var c = 0; c < n; c++) {
        widths[c] *= by;
      }
    } else {
      // Narrow columns get all they want, and the wide ones share the rest.
      var open = [for (var c = 0; c < n; c++) c], left = target;
      while (open.isNotEmpty) {
        final share = left / open.length;
        final done = open.where((c) => best[c] <= share).toList();
        final full = done.isNotEmpty ? done : open.where((c) => least[c] > share).toList();
        if (full.isEmpty) {
          for (final c in open) {
            widths[c] = share;
          }
          break;
        }
        for (final c in full) {
          widths[c] = done.isNotEmpty ? best[c] : least[c];
          left -= widths[c];
        }
        open = open.where((c) => !full.contains(c)).toList();
      }
    }
    final total = sum(widths) + space * (n + 1);
    final x0 = _x + left + (t.centered ? (room - total) / 2 : 0);
    final xs = [x0 + space];
    for (final w in widths) {
      xs.add(xs.last + w + space);
    }

    final outer = [
      ..._boxesOf(b),
      if (t.style != null) LaidBox(t.style!, left: x0, right: x0 + total),
    ];
    var from = 0, isFirst = true;
    while (from < t.rows.length) {
      // Rows that share a cell stay together.
      var to = from + 1;
      for (var r = from; r < to; r++) {
        for (final c in t.rows[r].cells) {
          to = math.max(to, math.min(r + c.rowspan, t.rows.length));
        }
      }
      final rows = t.rows.sublist(from, to);
      final heights = List.filled(rows.length, 0.0);
      final cells = <(int, book.Cell, LaidBox?, FlowBuilder, double)>[];
      for (final (r, row) in rows.indexed) {
        for (final cell in row.cells) {
          final end = math.min(cell.column + cell.colspan, n);
          final box = cell.style == null ? null : LaidBox(cell.style!);
          final width = xs[end] - space - xs[cell.column];
          final inner = _inside(cell, xs[cell.column], width, [...outer, ?box]);
          cells.add((r, cell, box, inner, width));
        }
      }
      double tall(int r, int span) =>
          heights.sublist(r, r + span).fold(0.0, (a, b) => a + b) + space * (span - 1);
      cells.sort((a, b) => a.$2.rowspan - b.$2.rowspan);
      for (final (r, cell, _, inner, _) in cells) {
        final more = _heightOf(cell, inner) - tall(r, cell.rowspan);
        if (more > 0) heights[r + cell.rowspan - 1] += more;
      }
      cells.sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2.column - b.$2.column);

      final height = tall(0, rows.length) + space;
      final above = isFirst ? gap : 0.0;
      if (height > style.size.height) {
        for (final c in cells) {
          for (final l in c.$4.blocks) {
            l.dispose();
          }
        }
        _spillRows(b, rows, above, isFirst: isFirst);
      } else {
        final top = _y + above;
        final group = Group(top, height, height)
          ..keepWithNext =
              isFirst &&
              to < t.rows.length &&
              rows.first.cells.every((c) => c.blocks.every(_isBold));
        for (final (r, cell, box, inner, width) in cells) {
          final cellTop = top + (r == 0 ? 0 : tall(0, r) + space);
          final cellHeight = tall(r, cell.rowspan);
          // Merged borders lie over those of the next cell.
          final over = t.spacing == 0 ? cell.style : null;
          box?.fixed = Rect.fromLTWH(
            xs[cell.column],
            cellTop,
            width + (over?.right.width ?? 0) * _em,
            cellHeight + (over?.bottom.width ?? 0) * _em,
          );
          if (box != null) group.boxes.add(box);
          final spare = cellHeight - _heightOf(cell, inner);
          final shift = switch (cell.valign) {
            book.VAlign.top => 0.0,
            book.VAlign.middle => spare / 2,
            book.VAlign.bottom => spare,
          };
          if (inner.blocks.isEmpty) {
            inner.blocks.add(
              LaidBlock(b, left: xs[cell.column], width: width)..boxes = [...outer, ?box],
            );
          } else if (cell.column > 0) {
            inner.blocks.first.isNextCell = true;
          }
          _take(inner, group, cellTop + cell.padTop * _em + shift);
        }
        if (group.blocks.isNotEmpty) {
          if (isFirst) {
            _putGroup(b, group, above);
          } else {
            for (final l in group.blocks) {
              for (final box in l.boxes) {
                if (box.fixed == null) box.last = l;
              }
            }
            blocks.addAll(group.blocks);
          }
          for (final box in outer) {
            box.first ??= group.blocks.first;
          }
          _y = top + height;
        }
      }
      isFirst = false;
      from = to;
    }
  }

  static bool _isBold(book.Block b) => b.runs.every((r) => r.weight >= 600);

  /// A table that does not fit is read cell by cell.
  void _spillRows(book.Block b, List<book.Row> rows, double gap, {bool isFirst = true}) {
    final all = [
      for (final r in rows)
        for (final c in r.cells) ...c.blocks,
    ];
    if (all.isEmpty) return;
    if (isFirst) {
      _spill(all, null, gap, b);
    } else {
      all.forEach(add);
    }
  }
}
