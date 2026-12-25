part of '../paged_reader.dart';

class _PagePainter extends CustomPainter {
  _PagePainter(this.reader, this.palette, this.tint) : super(repaint: reader);
  final PagedReader reader;
  final Palette palette;

  /// Done while the page is drawn, so the pictures stay as they are and turning pages
  /// costs the same.
  final ColorFilter? tint;

  @override
  void paint(Canvas canvas, Size size) {
    final ratio = reader.ratio;
    for (final (page, box) in reader.boxes) {
      final face = reader.faces[page];
      if (face == null && !reader.isScroll && !reader.isFailed(page)) continue;
      final width = (box.width * ratio).round();
      if (face == null) {
        // Not drawn yet.
        canvas.drawRect(box, Paint()..color = tint == null ? Palette.light.page : palette.page);
        if (reader.isFailed(page)) _say(canvas, box, 'This page cannot be shown.');
      } else {
        _draw(canvas, face.image, box, isExact: face.width == width);
      }
      if (reader.details[page] case final d?) {
        final scale = box.width / d.width;
        final at = box.topLeft + d.area.topLeft * scale;
        _draw(canvas, d.image, at & d.area.size * scale, isExact: d.width == width);
      }
      canvas.drawRect(
        box.inflate(.25),
        Paint()
          ..color = palette.line
          ..style = PaintingStyle.stroke
          ..strokeWidth = .5,
      );
      // Boxes of neighbouring lines overlap, so join them before painting.
      var selected = Path();
      for (final r in reader.selectionBoxes(page, box)) {
        selected = Path.combine(PathOperation.union, selected, Path()..addRect(r));
      }
      canvas.drawPath(selected, Paint()..color = palette.selection);
      if (reader.found case final found? when found.chapter == page) {
        for (final a in found.areas) {
          canvas.drawRect(
            Rect.fromLTRB(
              box.left + a.left * box.width,
              box.top + a.top * box.height,
              box.left + a.right * box.width,
              box.top + a.bottom * box.height,
            ),
            Paint()..color = Palette.light.found,
          );
        }
      }
      final hit = reader.hit;
      if (hit != null && hit.page == page) {
        canvas.drawRect(
          _Selecting._wordBox(box, hit.word),
          Paint()..color = tint == null ? Palette.light.wordMark : palette.wordMark,
        );
      }
    }
  }

  /// An exact image has one pixel for each of the screen and needs no filter. Others
  /// are stretched until the right one is ready.
  void _draw(Canvas canvas, ui.Image image, Rect to, {required bool isExact}) {
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      isExact ? to.topLeft & Size(image.width / reader.ratio, image.height / reader.ratio) : to,
      Paint()
        ..colorFilter = tint
        ..filterQuality = isExact ? FilterQuality.none : FilterQuality.medium,
    );
  }

  void _say(Canvas canvas, Rect box, String text) {
    final p = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(fontFamily: uiFont, fontSize: 13, color: Palette.light.quiet),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: math.max(box.width - 24, 0));
    p.paint(canvas, box.center - p.size.center(Offset.zero));
    p.dispose();
  }

  @override
  bool shouldRepaint(_PagePainter old) =>
      old.reader != reader || old.palette != palette || old.tint != tint;
}
