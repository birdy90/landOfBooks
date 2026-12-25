part of '../flow_layout.dart';

/// Raised or lowered text, or a small picture. Flutter cannot shift a baseline, so it is
/// painted separately over a placeholder.
class Inlay {
  Inlay.text(TextPainter this.painter, this.shift) : src = null, size = Size.zero;
  Inlay.picture(String this.src, this.size) : painter = null, shift = 0;
  final TextPainter? painter;
  final double shift;
  final String? src;
  final Size size;
}

/// An element with a background or borders, set in place.
class LaidBox {
  LaidBox(this.style, {this.left = 0, this.right = 0, this.bottom = 0});
  final book.BoxStyle style;
  final double left;
  final double right;

  /// From the box's edges to its first and last blocks.
  double top = 0;
  final double bottom;
  LaidBlock? first;
  LaidBlock? last;

  /// Around a table cell or a floating part: a rectangle in the flow. Other boxes are as
  /// tall as what is in them.
  Rect? fixed;
}

/// Blocks that stay on one page in fixed places: a table row or a floating part.
class Group {
  Group(this.y, this.height, this.advance);

  /// Position in the flow.
  final double y;
  final double height;

  /// How far the next block goes down. Zero when text flows around the group.
  final double advance;
  final blocks = <LaidBlock>[];

  /// Fixed boxes made for this group.
  final boxes = <LaidBox>{};
  bool keepWithNext = false;
}

/// A block, or a part of one, set at its final width.
class LaidBlock {
  LaidBlock(
    this.block, {
    required this.left,
    required this.width,
    this.painter,
    this.pieces = const [],
    this.inlays = const [],
    this.hasIndent = false,
  });

  final book.Block block;
  final TextPainter? painter;
  final double left;
  final double width;

  /// What the painter's text is made of.
  final List<Piece> pieces;
  final List<Inlay> inlays;

  /// The painter's text begins with a gap.
  final bool hasIndent;

  TextPainter? marker;
  Size imageSize = Size.zero;

  /// Position in the flow.
  double y = 0;

  /// Space above, and how much of it belongs to boxes that begin here. Only that part
  /// remains at the top of a page.
  double before = 0;
  double inside = 0;
  Group? group;
  List<LaidBox> boxes = const [];
  bool breakBefore = false;
  bool keepWithNext = false;
  bool keepTogether = false;
  final anchors = <String>[];

  /// Goes on with the text of the block before it, as after a big first letter.
  bool isJoined = false;

  /// The rest of a paragraph that was cut to flow around something.
  bool isContinued = false;

  /// Between this part of a paragraph and the next.
  String glue = '';

  /// The last character is a hyphen that the book does not have.
  bool hasOwnHyphen = false;

  /// Begins a table cell that is not the first in its row.
  bool isNextCell = false;

  /// Position of the block in the chapter, see [FlowPage.start].
  int start = 0;

  /// Which block of the chapter this is.
  int index = 0;
  late final List<ui.LineMetrics> lines = painter?.computeLineMetrics() ?? const [];

  double lineTop(int i) => lines[i].baseline - lines[i].ascent;
  double lineBottom(int i) => lines[i].baseline + lines[i].descent;

  /// Offset into the painter's text.
  int lineStart(int i) {
    final middle = (lineTop(i) + lineBottom(i)) / 2;
    return painter!
        .getLineBoundary(painter!.getPositionForOffset(Offset(lines[i].left, middle)))
        .start;
  }

  double get height => switch (block.kind) {
    book.BlockKind.text => painter!.height,
    book.BlockKind.image => imageSize.height,
    book.BlockKind.rule => math.max(1, (block.rule?.width ?? 0) * 16),
    book.BlockKind.table || book.BlockKind.float => 0,
  };

  /// Book text between two offsets of the painter's text.
  String bookText(int from, int to) {
    final out = StringBuffer();
    var at = hasIndent ? 1 : 0;
    final end = hasOwnHyphen ? math.min(to, painter!.plainText.length - 1) : to;
    for (final p in pieces) {
      final a = math.max(from - at, 0), b = math.min(end - at, p.length);
      if (a < b) out.write(p.isInlay ? p.text : p.text.substring(a, b));
      at += p.length;
      if (at >= end) break;
    }
    return out.toString();
  }

  /// The run at an offset of the painter's text.
  book.Run? runAt(int offset) {
    var at = hasIndent ? 1 : 0;
    for (final p in pieces) {
      if (offset >= at && offset < at + p.length) return p.run;
      at += p.length;
    }
    return null;
  }

  /// How much the block takes of the chapter's count: its characters without soft
  /// hyphens, and one more so that pictures and breaks count too.
  int get length {
    if (block.kind == book.BlockKind.table || block.kind == book.BlockKind.float) return 0;
    final chars = pieces.fold(0, (n, p) => n + withoutHyphens(p.text).length);
    return chars + glue.length + (isContinued ? 0 : 1) - (hasOwnHyphen ? 1 : 0);
  }

  void dispose() {
    painter?.dispose();
    marker?.dispose();
    for (final i in inlays) {
      i.painter?.dispose();
    }
  }
}

/// Part of a block on one page: lines [first] to [last], exclusive.
class Slice {
  const Slice(this.block, this.first, this.last, this.top);
  final LaidBlock block;
  final int first;
  final int last;

  /// Position on the page.
  final double top;

  double get _shift => block.lines.isEmpty ? 0 : block.lineTop(first);

  /// Moves block coordinates to page coordinates.
  Offset get origin => Offset(block.left, top - _shift);

  double get height =>
      block.lines.isEmpty ? block.height : block.lineBottom(last - 1) - block.lineTop(first);

  /// Offsets into the painter's text.
  (int, int) get range {
    final p = block.painter!;
    final end = last == block.lines.length ? p.plainText.length : block.lineStart(last);
    return (first == 0 ? 0 : block.lineStart(first), end);
  }

  /// Characters of the block before this slice, soft hyphens left out.
  int get skipped => _before(first);
  int _before(int line) =>
      line == 0 ? 0 : withoutHyphens(block.bookText(0, block.lineStart(line))).length;

  /// Where the line with a character of the block is on the page.
  double topOf(int offset) {
    var low = first, high = math.max(last - 1, first);
    while (low < high) {
      final middle = (low + high + 1) ~/ 2;
      _before(middle) <= offset ? low = middle : high = middle - 1;
    }
    return low == first ? top : top + block.lineTop(low) - _shift;
  }

  /// The first character of the block that is not above [y].
  int offsetAt(double y) {
    for (var i = first; i < last; i++) {
      final middle = (block.lineTop(i) + block.lineBottom(i)) / 2;
      if (top + middle - _shift >= y) return _before(i);
    }
    return block.lines.isEmpty ? 0 : _before(last - 1);
  }

  /// The book text on this page.
  String get text {
    if (block.painter == null) return '';
    final (from, to) = range;
    return block.bookText(from, to);
  }
}

String withoutHyphens(String text) => text.replaceAll(softHyphen, '');
