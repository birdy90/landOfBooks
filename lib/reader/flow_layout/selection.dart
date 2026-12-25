part of '../flow_layout.dart';

/// A word on a page, for highlighting and Look Up.
class WordHit {
  const WordHit(this.text, this.boxes, this.baseline, this.fontSize);
  final String text;
  final List<Rect> boxes;
  final Offset baseline;
  final double fontSize;
}

/// A place between letters: a block of the chapter and an offset into its painted text.
typedef FlowSpot = ({int block, int offset});

int compareSpots(FlowSpot a, FlowSpot b) =>
    a.block != b.block ? a.block - b.block : a.offset - b.offset;

extension Selecting on FlowPage {
  /// The letter nearest to a point.
  FlowSpot? spotAt(Offset point) {
    if (slices.isEmpty) return null;
    // Cells and floating parts stand side by side.
    num distance(Slice s) {
      final r = s.rect;
      final dy = math.max(0, math.max(r.top - point.dy, point.dy - r.bottom));
      final dx = math.max(0, math.max(r.left - point.dx, point.dx - r.right));
      return dy * 1000 + dx;
    }

    final s = slices.reduce((a, b) => distance(b) < distance(a) ? b : a);
    final p = s.block.painter;
    if (p == null) return (block: s.block.index, offset: 0);
    final (from, to) = s.range;
    final y = point.dy.clamp(s.top + 1, math.max(s.top + s.height - 1, s.top + 1)).toDouble();
    final at = p.getPositionForOffset(Offset(point.dx, y) - s.origin).offset;
    return (block: s.block.index, offset: at.clamp(from, to));
  }

  List<Rect> boxesBetween(
    FlowSpot a,
    FlowSpot b, {
    bool Function(double top, double bottom)? isSeen,
  }) => [
    for (final s in slices)
      if (isSeen?.call(s.top, s.top + s.height) ?? true)
        if (s.block.painter case final p? when s.block.index >= a.block && s.block.index <= b.block)
          ...() {
            var (from, to) = s.range;
            if (s.block.index == a.block) from = math.max(from, a.offset);
            if (s.block.index == b.block) to = math.min(to, b.offset);
            if (from >= to) return const <Rect>[];
            final range = TextRange(start: from, end: to);
            return selectionBoxes(
              p,
              range,
              height: ui.BoxHeightStyle.max,
            ).map((r) => r.shift(s.origin));
          }(),
  ];
}

/// Places as characters of the chapter, the same in every layout.
extension Offsets on FlowLayout {
  int offsetOf(FlowSpot spot) {
    final b = blocks[spot.block];
    if (b.painter == null) return b.start;
    return b.start + withoutHyphens(b.bookText(0, spot.offset)).length;
  }

  /// With [isEnd] the place is where something ends, which may be the end of a block.
  FlowSpot spotOf(int offset, {bool isEnd = false}) {
    LaidBlock? found;
    for (final b in blocks) {
      if (b.painter == null) continue;
      if (found != null && (isEnd ? b.start >= offset : b.start > offset)) break;
      found = b;
    }
    if (found == null) return (block: 0, offset: 0);
    final b = found, wanted = offset - found.start;
    var low = 0, high = b.painter!.plainText.length;
    while (low < high) {
      final middle = (low + high) ~/ 2;
      withoutHyphens(b.bookText(0, middle)).length < wanted ? low = middle + 1 : high = middle;
    }
    return (block: b.index, offset: low);
  }

  /// The text of the whole chapter for searching, and what turns a place in it into a
  /// place of the chapter.
  (String, int Function(int at)) searchable() {
    final out = StringBuffer();
    final starts = <(int, int)>[];
    var glue = '';
    for (final b in blocks) {
      final p = b.painter;
      if (p == null) continue;
      if (out.isNotEmpty) out.write(b.isJoined || b.isContinued ? glue : '\n');
      starts.add((out.length, b.start));
      out.write(withoutHyphens(b.bookText(0, p.plainText.length)));
      glue = b.glue;
    }
    return (
      out.toString(),
      (at) {
        final (from, start) = starts.lastWhere((s) => s.$1 <= at, orElse: () => starts.first);
        return start + at - from;
      },
    );
  }
}

extension SelectedText on FlowLayout {
  /// Text between two places as the book has it: no hyphens of ours, one line per
  /// paragraph.
  String textBetween(FlowSpot a, FlowSpot b) {
    final out = StringBuffer();
    var glue = '';
    for (final l in blocks.sublist(a.block, math.min(b.block + 1, blocks.length))) {
      final p = l.painter;
      if (p == null) continue;
      final from = l.index == a.block ? a.offset : 0;
      final to = l.index == b.block ? b.offset : p.plainText.length;
      if (from >= to) continue;
      if (out.isNotEmpty) out.write(l.isJoined ? glue : (l.isNextCell ? '\t' : '\n'));
      out.write(withoutHyphens(l.bookText(from, to)));
      glue = l.glue;
    }
    return out.toString();
  }

  /// The word with its parts from the neighbors, when it was cut to flow around
  /// something or begins with a big letter.
  String wholeWord(LaidBlock block, TextRange range) {
    final letters = RegExp(r'\p{L}+', unicode: true);
    var word = block.bookText(range.start, range.end);
    final at = block.index, end = block.painter!.plainText.length;
    if (range.start == 0 && block.isJoined && at > 0 && blocks[at - 1].glue.isEmpty) {
      final before = blocks[at - 1];
      final text = before.bookText(0, before.painter!.plainText.length);
      final last = letters.allMatches(text).lastOrNull;
      if (last != null && last.end == text.length) word = '${last[0]}$word';
    }
    if (range.end >= end - (block.hasOwnHyphen ? 1 : 0) && block.glue.isEmpty) {
      final next = at + 1 < blocks.length ? blocks[at + 1] : null;
      if (next != null && next.isJoined) {
        final text = next.bookText(0, next.painter!.plainText.length);
        word += letters.matchAsPrefix(text)?[0] ?? '';
      }
    }
    return word;
  }
}

extension WordLookup on FlowPage {
  /// [layout] is the one this page belongs to.
  WordHit? wordAt(Offset point, FlowLayout layout) {
    for (final s in slices) {
      final p = s.block.painter;
      if (p == null || !s.rect.inflate(4).contains(point)) continue;
      final position = p.getPositionForOffset(point - s.origin);
      final range = p.getWordBoundary(position);
      if (!range.textInside(p.plainText).contains(RegExp(r'\p{L}', unicode: true))) continue;
      final boxes = [for (final b in selectionBoxes(p, range)) b.shift(s.origin)];
      if (boxes.isEmpty || !boxes.any((b) => b.inflate(4).contains(point))) continue;
      final first = boxes.first;
      final line = s.block.lines.firstWhere(
        (l) => first.center.dy - s.origin.dy <= l.baseline + l.descent,
        orElse: () => s.block.lines.last,
      );
      final style = p.text!.getSpanForPosition(position)?.style;
      return WordHit(
        layout.wholeWord(s.block, range),
        boxes,
        Offset(first.left, s.origin.dy + line.baseline),
        style?.fontSize ?? first.height,
      );
    }
    return null;
  }

  /// The run with a link under a point.
  book.Run? linkAt(Offset point) {
    for (final s in slices) {
      final run = s.runAt(point);
      if (run?.href != null) return run;
    }
    return null;
  }
}
