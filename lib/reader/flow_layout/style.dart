part of '../flow_layout.dart';

/// Everything that changes where text lands on a page.
class FlowStyle {
  const FlowStyle({
    required this.size,
    required this.palette,
    this.fontSize = 18,
    this.lineHeight = 1.5,
    this.justify = false,
    this.typeface = Typeface.original,
    this.bookFonts = '',
    this.isEndless = false,
    this.isExact = false,
  });

  /// The text area of one page.
  final Size size;
  final double fontSize;
  final double lineHeight;
  final bool justify;
  final Typeface typeface;

  /// A whole chapter is one long page, for scrolling. The height only limits pictures.
  final bool isEndless;

  /// A part of a fixed page: the space above the first line counts too.
  final bool isExact;

  /// Fonts of the book are loaded under this prefix.
  final String bookFonts;
  static final sans = uiFont;
  static const mono = 'Menlo';
  final Palette palette;

  /// Width of a column with [letters] average characters in a line.
  double columnWidth(double letters, {required bool isCyrillic}) {
    final sample = isCyrillic ? _cyrillicSample : _latinSample;
    final p = TextPainter(
      text: TextSpan(
        text: sample,
        style: TextStyle(
          fontFamily: typeface.family,
          fontSize: fontSize,
          fontVariations: typeface.variations(fontSize, 400),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final column = p.width / sample.length * letters;
    p.dispose();
    return column.floorToDouble();
  }

  static const _cyrillicSample =
      'Съешь же ещё этих мягких французских булок, да выпей чаю. Шёл он долго, и '
      'всё ему казалось, что дорога кончится за тем холмом, где стоял старый дом.';
  static const _latinSample =
      'The quick brown fox jumps over the lazy dog. He walked for a long time, and '
      'it seemed to him that the road would end beyond the hill with the old house.';

  /// The line height of a book is meant for the normal setting, and grows with it.
  static const _normalLine = 1.5;

  /// [ground] is what the text stands on, if not the page. [isBody] text takes the
  /// reader's typeface even if the book has a font for it.
  TextStyle textStyle(book.Run r, double? lineHeight, Color? ground, {bool isBody = false}) {
    final own = r.familyName != null && !(isBody && typeface != Typeface.original);
    final back = r.background == null ? null : palette.ground(r.background!);
    final under = back ?? ground ?? palette.page;
    final color = switch (r) {
      // Light text on a dark block needs no change at night.
      book.Run(:final color?) =>
        contrast(Color(color), under) >= 4 ? Color(color) : palette.fromBook(color),
      book.Run(href: _?) => palette.accent,
      _ => palette.ink,
    };
    final family = switch (r.family) {
      book.Family.serif => typeface.family,
      book.Family.sans => sans,
      book.Family.mono => mono,
    };
    final height = lineHeight == null
        ? this.lineHeight
        : lineHeight * this.lineHeight / _normalLine;
    return TextStyle(
      fontSize: r.size * fontSize,
      height: math.max(height, 1),
      color: palette.readable(color, under),
      backgroundColor: back,
      fontWeight: FontWeight.values[((r.weight / 100).round() - 1).clamp(0, 8)],
      fontStyle: r.italic ? FontStyle.italic : FontStyle.normal,
      fontFamily: own ? '$bookFonts${r.familyName}' : family,
      fontFamilyFallback: own ? [family] : null,
      fontVariations: r.family == book.Family.serif && !own
          ? typeface.variations(r.size * fontSize, r.weight.toDouble())
          : null,
      letterSpacing: r.letterSpacing == 0 ? null : r.letterSpacing * fontSize,
      fontFeatures: r.smallCaps ? const [ui.FontFeature.enable('smcp')] : null,
      decoration: TextDecoration.combine([
        if (r.underline) TextDecoration.underline,
        if (r.strike) TextDecoration.lineThrough,
      ]),
    );
  }

  /// Text ends up on the same pages; only the colors may differ.
  bool hasSamePages(FlowStyle other) =>
      other.size == size &&
      other.fontSize == fontSize &&
      other.lineHeight == lineHeight &&
      other.typeface == typeface;

  @override
  bool operator ==(Object other) =>
      other is FlowStyle &&
      other.size == size &&
      other.fontSize == fontSize &&
      other.lineHeight == lineHeight &&
      other.justify == justify &&
      other.typeface == typeface &&
      other.bookFonts == bookFonts &&
      other.isEndless == isEndless &&
      other.isExact == isExact &&
      other.palette == palette;

  @override
  int get hashCode =>
      Object.hash(size, fontSize, lineHeight, justify, typeface, bookFonts, isEndless, palette);
}
