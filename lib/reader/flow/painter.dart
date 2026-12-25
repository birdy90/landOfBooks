part of '../flow_reader.dart';

class _FlowPainter extends CustomPainter {
  _FlowPainter(this.reader, this.palette, this.onWallpaper) : super(repaint: reader);
  final bool onWallpaper;

  /// Text has no pages of its own, so over a wallpaper it gets a sheet to lie on.
  void _paintSheet(Canvas canvas, Size size) {
    final shown = reader.shown.toList();
    if (shown.isEmpty) return;
    const pad = 36.0;
    final width = shown.first.part.layout!.style.size.width;
    final left = shown.map((s) => s.at.dx).reduce(math.min) - pad;
    final right = shown.map((s) => s.at.dx).reduce(math.max) + width + pad;
    final sheet = Rect.fromLTRB(left, reader.isScroll ? 0 : 8, right, size.height - (reader.isScroll ? 0 : 8));
    canvas.drawRRect(
      RRect.fromRectAndRadius(sheet, Radius.circular(reader.isScroll ? 0 : 6)),
      Paint()..color = palette.page,
    );
  }
  final FlowReader reader;
  final Palette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final r = reader;
    if (onWallpaper) _paintSheet(canvas, size);
    for (final (:part, page: index, :at) in r.shown) {
      final layout = part.layout!, page = layout.pages[index];
      // A long page has much that is out of sight.
      final from = -at.dy - 100, to = size.height - at.dy + 100;
      bool isSeen(double top, double bottom) => !r.isScroll || (bottom > from && top < to);
      canvas.save();
      canvas.translate(at.dx, at.dy);
      for (final box in page.boxes) {
        if (isSeen(box.rect.top, box.rect.bottom)) paintBox(canvas, box, palette, r.fontSize);
      }
      for (final m in r.marks) {
        // Notes on pages have no text to be drawn over.
        if (m.kind != MarkKind.note || m.chapter != part.index || m.end == m.offset) continue;
        for (final box in r._boxes(part, index, m.offset, m.end)) {
          if (isSeen(box.top, box.bottom)) canvas.drawRect(box, Paint()..color = palette.wordMark);
        }
      }
      if (r.found case final found? when found.chapter == part.index) {
        for (final box in r._boxes(part, index, found.offset, found.end)) {
          if (isSeen(box.top, box.bottom)) canvas.drawRect(box, Paint()..color = palette.found);
        }
      }
      if (r._selectedIn(part.index) case (final a, final b)) {
        var selected = Path();
        for (final box in page.boxesBetween(a, b, isSeen: isSeen)) {
          selected = Path.combine(PathOperation.union, selected, Path()..addRect(box));
        }
        canvas.drawPath(selected, Paint()..color = palette.selection);
      }
      if (r._hitPage == (part.index, index)) {
        for (final b in r.hit?.boxes ?? const <Rect>[]) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(b, const Radius.circular(3)),
            Paint()..color = palette.wordMark,
          );
        }
      }
      for (final s in page.slices) {
        if (!isSeen(s.top, s.top + s.height)) continue;
        s.paint(canvas, part.pictures, r._ratio, layout.style);
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_FlowPainter old) =>
      old.reader != reader || old.palette != palette || old.onWallpaper != onWallpaper;
}
