part of '../flow_layout.dart';

List<FlowPage> _paginate(List<LaidBlock> blocks, FlowStyle s) {
  const slack = 0.5;
  final height = s.isEndless ? double.infinity : s.size.height;
  final pages = [FlowPage()];
  var y = 0.0;

  void newPage() {
    pages.add(FlowPage());
    y = 0;
  }

  /// Space a block needs before it may start on this page.
  double startHeight(LaidBlock b) {
    if (b.group case final g?) return g.height;
    if (b.lines.length <= 3 || b.keepTogether) return b.height;
    return b.lineBottom(1) - b.lineTop(0);
  }

  /// Blocks in the same step: a whole group, or one.
  int stepOf(LaidBlock b) => b.group?.blocks.length ?? 1;

  for (var i = 0; i < blocks.length; i += stepOf(blocks[i])) {
    final b = blocks[i];
    if (b.breakBefore && pages.last.slices.isNotEmpty) {
      s.isEndless ? y += s.fontSize * 3 : newPage();
    }
    final gap = pages.last.slices.isEmpty && !s.isExact ? b.inside : b.before;

    // A heading must not be the last thing on a page.
    var need = startHeight(b);
    for (var j = i; blocks[j].keepWithNext;) {
      j += stepOf(blocks[j]);
      if (j >= blocks.length) break;
      need += blocks[j].before + startHeight(blocks[j]);
      if (need > height) break;
    }
    if (y + gap + need > height + slack && need <= height && pages.last.slices.isNotEmpty) {
      newPage();
      y = b.inside;
    } else {
      y += gap;
    }

    if (b.group case final group?) {
      if (y + group.height > height + slack && pages.last.slices.isNotEmpty) newPage();
      for (final l in group.blocks) {
        pages.last.slices.add(Slice(l, 0, l.lines.length, y + l.y - group.y));
      }
      y += group.advance;
      continue;
    }

    if (b.lines.isEmpty) {
      if (y + b.height > height + slack && pages.last.slices.isNotEmpty) newPage();
      pages.last.slices.add(Slice(b, 0, 0, y));
      y += b.height;
      continue;
    }

    var first = 0;
    while (first < b.lines.length) {
      final top = b.lineTop(first);
      var last = first;
      while (last < b.lines.length && y + b.lineBottom(last) - top <= height + slack) {
        last++;
      }
      if (last == first) {
        if (pages.last.slices.isNotEmpty) {
          newPage();
          continue;
        }
        last = first + 1; // One line taller than the page: let it be clipped.
      }
      // Do not leave a single line for the next page.
      if (b.lines.length - last == 1 && last - first > 2) last--;
      pages.last.slices.add(Slice(b, first, last, y));
      y += b.lineBottom(last - 1) - top;
      first = last;
      if (first < b.lines.length) newPage();
    }
  }
  for (final p in pages) {
    p.boxes = _boxesOn(p, height);
  }
  return pages;
}

List<PageBox> _boxesOn(FlowPage page, double height) {
  final found = <LaidBox, PageBox>{};
  for (final s in page.slices) {
    for (final box in s.block.boxes) {
      if (box.fixed case final r?) {
        found[box] ??= (
          style: box.style,
          rect: r.translate(0, s.top - s.block.y),
          isCutAbove: false,
          isCutBelow: false,
        );
        continue;
      }
      final old = found[box];
      final begins = identical(box.first, s.block) && s.first == 0;
      final ends = identical(box.last, s.block) && s.last == s.block.lines.length;
      // A group is as tall as its tallest part.
      final group = s.block.group;
      final from = group == null ? s.top : s.top - s.block.y + group.y;
      final to = group == null ? s.top + s.height : from + group.height;
      final top = old?.rect.top ?? from - (begins ? box.top : 0);
      final bottom = math.max(old?.rect.bottom ?? top, to + (ends ? box.bottom : 0));
      found[box] = (
        style: box.style,
        rect: Rect.fromLTRB(box.left, top, box.right, math.min(bottom, height + 10)),
        isCutAbove: old?.isCutAbove ?? !begins,
        isCutBelow: !ends,
      );
    }
  }
  return found.values.toList();
}
