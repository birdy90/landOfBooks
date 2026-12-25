part of '../flow_layout.dart';

/// Draws the background and the borders of a box. A rem of the border is [em] wide.
void paintBox(Canvas canvas, PageBox box, Palette palette, double em) {
  final s = box.style, r = box.rect;
  final radius = Radius.circular(s.radius * em);
  final shape = RRect.fromRectAndCorners(
    r,
    topLeft: box.isCutAbove ? Radius.zero : radius,
    topRight: box.isCutAbove ? Radius.zero : radius,
    bottomLeft: box.isCutBelow ? Radius.zero : radius,
    bottomRight: box.isCutBelow ? Radius.zero : radius,
  );
  if (s.background case final c?) canvas.drawRRect(shape, Paint()..color = palette.ground(c));
  final sides = [s.top, s.right, s.bottom, s.left];
  if (sides.every((b) => b == s.top) && s.radius > 0 && s.top.width > 0) {
    final width = s.top.width * em;
    // On the side cut by a page the frame runs out of sight.
    final far = s.radius * em + width;
    final whole = Rect.fromLTRB(
      r.left,
      box.isCutAbove ? r.top - far : r.top,
      r.right,
      box.isCutBelow ? r.bottom + far : r.bottom,
    );
    canvas
      ..save()
      ..clipRect(r);
    canvas.drawRRect(
      RRect.fromRectAndRadius(whole, radius).deflate(width / 2),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..color = _lineColor(s.top, palette),
    );
    canvas.restore();
    return;
  }
  final (top, right, bottom, left) = (
    s.top.width * em / 2,
    s.right.width * em / 2,
    s.bottom.width * em / 2,
    s.left.width * em / 2,
  );
  if (!box.isCutAbove) {
    paintLine(canvas, r.topLeft + Offset(0, top), r.topRight + Offset(0, top), s.top, palette, em);
  }
  if (!box.isCutBelow) {
    final at = Offset(0, -bottom);
    paintLine(canvas, r.bottomLeft + at, r.bottomRight + at, s.bottom, palette, em);
  }
  paintLine(
    canvas,
    r.topLeft + Offset(left, 0),
    r.bottomLeft + Offset(left, 0),
    s.left,
    palette,
    em,
  );
  paintLine(
    canvas,
    r.topRight - Offset(right, 0),
    r.bottomRight - Offset(right, 0),
    s.right,
    palette,
    em,
  );
}

Color _lineColor(book.Border b, Palette palette) =>
    b.color == null ? palette.ink : palette.fromBook(b.color!);

void paintLine(Canvas canvas, Offset a, Offset b, book.Border line, Palette palette, double em) {
  final width = line.width * em;
  if (width <= 0) return;
  final paint = Paint()
    ..color = _lineColor(line, palette)
    ..strokeWidth = width;
  final length = (b - a).distance;
  if (length <= 0) return;
  final step = (b - a) / length;
  switch (line.kind) {
    case book.LineKind.solid:
      canvas.drawLine(a, b, paint);
    case book.LineKind.double:
      final off = Offset(-step.dy, step.dx) * (width / 3);
      paint.strokeWidth = math.max(width / 3, .5);
      canvas.drawLine(a + off, b + off, paint);
      canvas.drawLine(a - off, b - off, paint);
    case book.LineKind.dashed || book.LineKind.dotted:
      final isDotted = line.kind == book.LineKind.dotted;
      final dash = width * (isDotted ? 1 : 3), gap = width * 2;
      for (var x = 0.0; x < length; x += dash + gap) {
        canvas.drawLine(a + step * x, a + step * math.min(x + dash, length), paint);
      }
  }
}

extension SlicePainting on Slice {
  /// Pictures in this slice and where they go.
  List<(String, Rect)> get pictures {
    final size = block.imageSize;
    if (!size.isEmpty) {
      final left = block.left + (block.width - size.width) / 2;
      return [(block.block.image!, Rect.fromLTWH(left, top, size.width, size.height))];
    }
    if (block.inlays.every((i) => i.src == null)) return const [];
    return [
      for (final (inlay, box) in _inlays)
        if (inlay.src case final src?) (src, origin + Offset(box.left, box.top) & inlay.size),
    ];
  }

  /// Inlays with their places in the painter.
  Iterable<(Inlay, TextBox)> get _inlays sync* {
    final boxes = block.painter!.inlinePlaceholderBoxes ?? const [];
    final skip = block.hasIndent ? 1 : 0;
    for (final (i, inlay) in block.inlays.indexed) {
      if (i + skip < boxes.length) yield (inlay, boxes[i + skip]);
    }
  }

  /// [images] are already scaled to device pixels, by source. [ratio] is the number of
  /// those in a point.
  void paint(Canvas canvas, Map<String, ui.Image> images, double ratio, FlowStyle style) {
    final b = block;
    for (final (src, rect) in pictures) {
      final image = images[src];
      if (image == null) continue;
      canvas.save();
      canvas.scale(1 / ratio);
      final at = rect.topLeft * ratio;
      canvas.drawImage(image, Offset(at.dx.roundToDouble(), at.dy.roundToDouble()), Paint());
      canvas.restore();
    }
    if (b.block.kind == book.BlockKind.rule) {
      final middle = top + b.height / 2;
      final from = Offset(b.left, middle), to = Offset(b.left + b.width, middle);
      if (b.block.rule case final line?) {
        paintLine(canvas, from, to, line, style.palette, 16);
      } else {
        canvas.drawLine(from, to, Paint()..color = style.palette.line);
      }
    }
    if (b.painter == null) return;
    canvas.save();
    // Clip vertically only, so a hanging glyph at the side stays visible.
    canvas.clipRect(Rect.fromLTWH(b.left - 80, top, b.width + 160, height));
    b.painter!.paint(canvas, origin);
    if (first == 0) b.marker?.paint(canvas, origin - Offset(b.marker!.width + 8, 0));
    for (final (inlay, box) in _inlays) {
      final painter = inlay.painter;
      if (painter == null) continue;
      final line = b.lines.firstWhere(
        (l) => box.bottom <= l.baseline + l.descent + 0.5,
        orElse: () => b.lines.last,
      );
      final ascent = painter.computeDistanceToActualBaseline(TextBaseline.alphabetic);
      painter.paint(canvas, origin + Offset(box.left, line.baseline - inlay.shift - ascent));
    }
    canvas.restore();
  }

  /// The run under a point of the page. Raised text is as easy to hit as the rest.
  book.Run? runAt(Offset point) {
    final p = block.painter;
    if (p == null || !rect.inflate(2).contains(point)) return null;
    final at = point - origin;
    for (final (i, (_, box)) in _inlays.indexed) {
      final line = block.lines.firstWhere(
        (l) => box.bottom <= l.baseline + l.descent + 0.5,
        orElse: () => block.lines.last,
      );
      final area = Rect.fromLTRB(
        box.left,
        line.baseline - line.ascent,
        box.right,
        line.baseline + line.descent,
      );
      if (area.inflate(3).contains(at)) {
        return block.pieces.where((p) => p.isInlay).elementAt(i).run;
      }
    }
    final position = p.getPositionForOffset(at);
    for (final offset in [position.offset, position.offset - 1]) {
      if (offset < 0) continue;
      final boxes = p.getBoxesForSelection(
        TextSelection(baseOffset: offset, extentOffset: offset + 1),
      );
      if (boxes.any((b) => b.toRect().contains(at))) return block.runAt(offset);
    }
    return null;
  }

  Rect get rect => Rect.fromLTWH(block.left, top, block.width, height);
}
