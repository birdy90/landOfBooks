import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../core/rust/book.dart' as book;
import '../ui/tokens.dart';
import 'flow_builder.dart';
import 'typefaces.dart';

part 'flow_layout/blocks.dart';
part 'flow_layout/paginate.dart';
part 'flow_layout/painting.dart';
part 'flow_layout/selection.dart';
part 'flow_layout/style.dart';

/// A box on one page. A side where it goes on to another page has no line.
typedef PageBox = ({book.BoxStyle style, Rect rect, bool isCutAbove, bool isCutBelow});

class FlowPage {
  final slices = <Slice>[];

  /// The outer ones first.
  List<PageBox> boxes = const [];

  /// Where the page begins, in characters from the start of the chapter. The count
  /// comes from the book alone, so it is the same in every layout.
  late final int start = slices.isEmpty ? 0 : slices.first.block.start + slices.first.skipped;
  String get text => slices.map((s) => s.text).join();
}

/// A chapter split into pages.
class FlowLayout {
  FlowLayout._(this.style, this.blocks, this.pages, this.length);

  factory FlowLayout(book.Chapter chapter, FlowStyle style) {
    final builder = FlowBuilder(style, chapter);
    chapter.blocks.forEach(builder.add);
    return builder.finish();
  }

  factory FlowLayout.from(List<LaidBlock> blocks, FlowStyle style) {
    var length = 0;
    for (final (i, b) in blocks.indexed) {
      b.index = i;
      b.start = length;
      length += b.length;
    }
    return FlowLayout._(style, blocks, _paginate(blocks, style), length);
  }

  final FlowStyle style;
  final List<LaidBlock> blocks;
  final List<FlowPage> pages;

  /// Characters in the chapter, in the units of [FlowPage.start].
  final int length;

  /// The page that contains a position of the chapter.
  int pageAt(int offset) {
    var low = 0, high = pages.length - 1;
    while (low < high) {
      final middle = (low + high + 1) ~/ 2;
      if (pages[middle].start <= offset) {
        low = middle;
      } else {
        high = middle - 1;
      }
    }
    return low;
  }

  /// The page with an element that links point to. The first page if there is none.
  int pageOf(String? anchor) => pageAt(startOf(anchor));
  int startOf(String? anchor) {
    if (anchor == null) return 0;
    return blocks.where((b) => b.anchors.contains(anchor)).firstOrNull?.start ?? 0;
  }

  // One long page

  /// Down to the last line.
  late final double height = [
    for (final s in pages.first.slices) s.top + s.height,
    for (final b in pages.first.boxes) b.rect.bottom,
  ].fold(0, math.max);

  /// Where a position of the chapter is on the long page.
  double topOf(int offset) {
    if (pages.first.slices.isEmpty) return 0;
    final s = pages.first.slices.lastWhere(
      (s) => s.block.start <= offset,
      orElse: () => pages.first.slices.first,
    );
    return offset <= 0 ? 0 : s.topOf(offset - s.block.start);
  }

  /// The first position that is not above [y].
  int offsetAt(double y) {
    if (y <= 0) return 0;
    for (final s in pages.first.slices) {
      if (s.top + s.height > y) return s.block.start + s.offsetAt(y);
    }
    return math.max(length - 1, 0);
  }

  void dispose() {
    for (final b in blocks) {
      b.dispose();
    }
  }
}

const softHyphen = '\u00AD';

double hyphenWidth(TextStyle style) {
  final p = TextPainter(
    text: TextSpan(text: '-', style: style),
    textDirection: TextDirection.ltr,
  )..layout();
  final width = p.width;
  p.dispose();
  return width;
}

/// Boxes around a selection, including the hyphens painted at line ends, which
/// Flutter leaves out.
List<Rect> selectionBoxes(
  TextPainter p,
  TextRange range, {
  ui.BoxHeightStyle height = ui.BoxHeightStyle.tight,
}) {
  final text = p.plainText;
  final boxes = [
    for (final b in p.getBoxesForSelection(
      TextSelection(baseOffset: range.start, extentOffset: range.end),
      boxHeightStyle: height,
    ))
      b.toRect(),
  ];
  for (final (i, box) in boxes.indexed) {
    final end = p.getLineBoundary(p.getPositionForOffset(box.centerRight - const Offset(1, 0))).end;
    if (end == 0 || end > range.end || end >= text.length || text[end - 1] != softHyphen) continue;
    final caret = p.getOffsetForCaret(TextPosition(offset: end - 1), Rect.zero).dx;
    if ((caret - box.right).abs() > 1) continue; // Not the last box of the line.
    final style = p.text!.getSpanForPosition(TextPosition(offset: end - 1))?.style;
    boxes[i] = Rect.fromLTRB(
      box.left,
      box.top,
      box.right + hyphenWidth(style ?? const TextStyle()),
      box.bottom,
    );
  }
  return boxes;
}

/// A zero-height gap whose size comes from [PlaceholderDimensions].
class WidgetSpanPlaceholder extends PlaceholderSpan {
  const WidgetSpanPlaceholder();

  @override
  void build(
    ui.ParagraphBuilder builder, {
    TextScaler textScaler = TextScaler.noScaling,
    List<PlaceholderDimensions>? dimensions,
  }) {
    final d = dimensions![builder.placeholderCount];
    builder.addPlaceholder(d.size.width, d.size.height, d.alignment);
  }

  @override
  bool visitChildren(InlineSpanVisitor visitor) => visitor(this);
  @override
  bool visitDirectChildren(InlineSpanVisitor visitor) => true;
  @override
  InlineSpan? getSpanForPositionVisitor(TextPosition position, Accumulator offset) {
    offset.increment(1);
    return null;
  }

  @override
  int? codeUnitAtVisitor(int index, Accumulator offset) {
    final here = index - offset.value;
    offset.increment(1);
    return here == 0 ? 0xFFFC : null;
  }

  @override
  RenderComparison compareTo(InlineSpan other) =>
      identical(this, other) ? RenderComparison.identical : RenderComparison.layout;
}
