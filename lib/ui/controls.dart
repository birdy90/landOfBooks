import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'tokens.dart';

/// Rebuilds with the pointer over it.
class Hover extends StatefulWidget {
  const Hover({super.key, required this.builder, this.cursor = MouseCursor.defer});
  final Widget Function(BuildContext context, bool over) builder;
  final MouseCursor cursor;

  @override
  State<Hover> createState() => _HoverState();
}

class _HoverState extends State<Hover> {
  bool _over = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: widget.cursor,
    onEnter: (_) => setState(() => _over = true),
    onExit: (_) => setState(() => _over = false),
    child: widget.builder(context, _over),
  );
}

/// The surface of everything that lies over the window.
class Floating extends StatelessWidget {
  const Floating({super.key, required this.child, this.padding, this.width, this.height});
  final Widget child;
  final EdgeInsets? padding;
  final double? width;
  final double? height;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Container(
      width: width,
      height: height,
      padding: padding,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: p.page,
        borderRadius: BorderRadius.circular(Sizes.floatingRadius),
        border: Border.all(color: p.line, width: .5),
        boxShadow: [BoxShadow(color: p.shadow, blurRadius: 24, offset: const Offset(0, 6))],
      ),
      child: child,
    );
  }
}

/// Lets something come up quietly when it is first shown.
class Appear extends StatelessWidget {
  const Appear({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder(
    tween: Tween(begin: 0.0, end: 1.0),
    duration: Motion.quick,
    curve: Motion.curve,
    builder: (context, t, child) => Opacity(
      opacity: t,
      child: Transform.translate(offset: Offset(0, 6 * (1 - t)), child: child),
    ),
    child: child,
  );
}

class IconButton extends StatelessWidget {
  const IconButton(
    this.icon, {
    super.key,
    required this.label,
    required this.onTap,
    this.size = const Size(30, Sizes.tabHeight),
    this.selected = false,
    this.iconSize = 15,
  });
  final Glyph icon;
  final String label;
  final VoidCallback onTap;
  final Size size;
  final double iconSize;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Semantics(
      button: true,
      label: label,
      child: Hover(
        builder: (context, over) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            width: size.width,
            height: size.height,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected
                  ? p.tab
                  : over
                  ? p.hover
                  : null,
              borderRadius: BorderRadius.circular(Sizes.radius),
            ),
            child: CustomPaint(
              size: Size.square(iconSize),
              painter: _GlyphPainter(icon, selected ? p.ink : p.quiet),
            ),
          ),
        ),
      ),
    );
  }
}

/// Opens a context menu under itself.
class MenuButton extends StatelessWidget {
  const MenuButton({super.key, required this.onOpen});

  /// Gets the place for the menu in the window.
  final ValueChanged<Offset> onOpen;

  @override
  Widget build(BuildContext context) => IconButton(
    Glyph.more,
    label: 'Book menu',
    size: const Size(22, 20),
    iconSize: 14,
    onTap: () {
      final box = context.findRenderObject()! as RenderBox;
      onOpen(box.localToGlobal(Offset(0, box.size.height + 2)));
    },
  );
}

/// A line or a few of text to type into. Esc clears it, and on an empty one leaves it.
class Field extends StatefulWidget {
  const Field({
    super.key,
    required this.hint,
    required this.onTyping,
    this.initial = '',
    this.onChanged,
    this.onSubmitted,
    this.onEscape,
    this.onDone,
    this.focus,
    this.lines = 1,
    this.autofocus = false,
  });
  final String hint;

  /// Told when the field takes the keyboard and when it gives it back.
  final void Function(Object field, bool to) onTyping;
  final String initial;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  /// Instead of clearing and leaving.
  final VoidCallback? onEscape;

  /// Command or Ctrl with Return, for a field of several lines.
  final VoidCallback? onDone;
  final FocusNode? focus;
  final int lines;
  final bool autofocus;

  @override
  State<Field> createState() => _FieldState();
}

class _FieldState extends State<Field> {
  late final _text = TextEditingController(text: widget.initial);
  late final _focus = widget.focus ?? FocusNode();
  bool _hadFocus = false;

  @override
  void initState() {
    super.initState();
    _focus.onKeyEvent = _onKey;
    _focus.addListener(_onFocus);
    _text.addListener(() => setState(() {}));
    if (widget.autofocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focus.requestFocus();
      });
    }
  }

  void _onFocus() {
    if (_focus.hasFocus == _hadFocus) return;
    _hadFocus = _focus.hasFocus;
    widget.onTyping(this, _hadFocus);
    setState(() {});
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final isReturn =
        e.logicalKey == LogicalKeyboardKey.enter ||
        e.logicalKey == LogicalKeyboardKey.numpadEnter;
    final keys = HardwareKeyboard.instance;
    if (isReturn && (keys.isMetaPressed || keys.isControlPressed) && widget.onDone != null) {
      widget.onDone!();
      return KeyEventResult.handled;
    }
    if (e.logicalKey != LogicalKeyboardKey.escape) return KeyEventResult.ignored;
    if (widget.onEscape case final escape?) {
      escape();
    } else if (_text.text.isEmpty) {
      _focus.unfocus();
    } else {
      _text.clear();
      widget.onChanged?.call('');
    }
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocus);
    if (_hadFocus) widget.onTyping(this, false);
    if (widget.focus == null) _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final style = TextStyle(fontFamily: uiFont, fontSize: 13, height: 1.35, color: p.ink);
    return MouseRegion(
      cursor: SystemMouseCursors.text,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _focus.requestFocus,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
          decoration: BoxDecoration(
            color: p.hover,
            borderRadius: BorderRadius.circular(Sizes.radius),
            border: Border.all(color: p.accent.withValues(alpha: _focus.hasFocus ? 1 : 0)),
          ),
          child: Stack(
            children: [
              if (_text.text.isEmpty) Text(widget.hint, style: style.copyWith(color: p.faint)),
              EditableText(
                controller: _text,
                focusNode: _focus,
                style: style,
                minLines: widget.lines,
                maxLines: widget.lines,
                cursorColor: p.accent,
                backgroundCursorColor: p.faint,
                selectionColor: p.selection,
                onChanged: widget.onChanged,
                onSubmitted: widget.onSubmitted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum Glyph { home, plus, minus, close, back, forward, contents, pages, settings, more, search, bookmark, bookmarked, note, bookmarkAdd, noteAdd, rotate, trash, fitWidth, pagesAuto, onePage, twoPages, scroll, firstAlone, firstWithOthers, folder, picture }

class GlyphIcon extends StatelessWidget {
  const GlyphIcon(this.glyph, {super.key, required this.color, this.size = 15});
  final Glyph glyph;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _GlyphPainter(glyph, color));
}

/// Line icons on a 16 by 16 grid.
class _GlyphPainter extends CustomPainter {
  const _GlyphPainter(this.glyph, this.color);
  final Glyph glyph;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 16);
    Rect box(double left, double top, double right, double bottom) =>
        Rect.fromLTRB(left, top, right, bottom);
    final path = switch (glyph) {
      // A page between arrows that reach for the sides of the window.
      Glyph.fitWidth =>
        Path()
          ..addRect(box(5.5, 3, 10.5, 13))
          ..moveTo(3, 5.8)
          ..lineTo(1, 8)
          ..lineTo(3, 10.2)
          ..moveTo(13, 5.8)
          ..lineTo(15, 8)
          ..lineTo(13, 10.2),
      Glyph.onePage => Path()..addRect(box(4, 2.5, 12, 13.5)),
      Glyph.twoPages =>
        Path()
          ..addRect(box(1.5, 3, 8, 13))
          ..addRect(box(8, 3, 14.5, 13)),
      // A page with the ends of its neighbors above and below.
      Glyph.scroll =>
        Path()
          ..addRect(box(4, 5, 12, 11))
          ..moveTo(4, 1)
          ..lineTo(4, 2.5)
          ..lineTo(12, 2.5)
          ..lineTo(12, 1)
          ..moveTo(4, 15)
          ..lineTo(4, 13.5)
          ..lineTo(12, 13.5)
          ..lineTo(12, 15),
      // Two pages, and the dashed edge of a third one.
      Glyph.pagesAuto =>
        Path()
          ..addRect(box(1, 3, 6, 13))
          ..addRect(box(6, 3, 11, 13))
          ..moveTo(13, 3)
          ..lineTo(15, 3)
          ..lineTo(15, 4.5)
          ..moveTo(15, 7)
          ..lineTo(15, 9)
          ..moveTo(15, 11.5)
          ..lineTo(15, 13)
          ..lineTo(13, 13),
      // The first page alone, or with its neighbor, and below them the next two, which
      // go on past the edge.
      Glyph.firstAlone || Glyph.firstWithOthers =>
        Path()
          ..addPath(
            glyph == Glyph.firstAlone
                ? (Path()..addRect(box(5, 1, 11, 8.5)))
                : (Path()
                    ..addRect(box(2, 1, 8, 8.5))
                    ..addRect(box(8, 1, 14, 8.5))),
            Offset.zero,
          )
          ..moveTo(2, 15)
          ..lineTo(2, 11.5)
          ..lineTo(14, 11.5)
          ..lineTo(14, 15)
          ..moveTo(8, 11.5)
          ..lineTo(8, 15),
      // Three quarters of a circle, with the head pointing clockwise.
      Glyph.rotate =>
        Path()
          ..addArc(Rect.fromCircle(center: const Offset(8, 8.5), radius: 5), 0, math.pi * 1.5)
          ..moveTo(6.2, 1.5)
          ..lineTo(8.4, 3.5)
          ..lineTo(6.2, 5.5),
      Glyph.trash =>
        Path()
          ..moveTo(2.8, 4.2)
          ..lineTo(13.2, 4.2)
          ..moveTo(6, 4)
          ..lineTo(6, 2.4)
          ..lineTo(10, 2.4)
          ..lineTo(10, 4)
          ..moveTo(4.2, 4.4)
          ..lineTo(4.8, 13.6)
          ..lineTo(11.2, 13.6)
          ..lineTo(11.8, 4.4),
      // A frame with a hill and the sun.
      Glyph.picture =>
        Path()
          ..addRRect(RRect.fromLTRBR(1.8, 2.8, 14.2, 13.2, const Radius.circular(1.5)))
          ..moveTo(2.5, 12)
          ..lineTo(6.5, 8)
          ..lineTo(9, 10.5)
          ..lineTo(11, 8.5)
          ..lineTo(14, 11.5)
          ..addOval(Rect.fromCircle(center: const Offset(10.5, 5.8), radius: 1)),
      Glyph.folder =>
        Path()
          ..moveTo(1.8, 3.2)
          ..lineTo(6.2, 3.2)
          ..lineTo(7.8, 5)
          ..lineTo(14.2, 5)
          ..lineTo(14.2, 13)
          ..lineTo(1.8, 13)
          ..close(),
      Glyph.home =>
        Path()
          ..moveTo(1.8, 7.6)
          ..lineTo(8, 2.2)
          ..lineTo(14.2, 7.6)
          ..moveTo(3.4, 6.6)
          ..lineTo(3.4, 13.6)
          ..lineTo(12.6, 13.6)
          ..lineTo(12.6, 6.6),
      Glyph.plus =>
        Path()
          ..moveTo(8, 2.5)
          ..lineTo(8, 13.5)
          ..moveTo(2.5, 8)
          ..lineTo(13.5, 8),
      Glyph.more =>
        Path()
          ..addOval(Rect.fromCircle(center: const Offset(3, 8), radius: .7))
          ..addOval(Rect.fromCircle(center: const Offset(8, 8), radius: .7))
          ..addOval(Rect.fromCircle(center: const Offset(13, 8), radius: .7)),
      Glyph.minus =>
        Path()
          ..moveTo(2.5, 8)
          ..lineTo(13.5, 8),
      Glyph.contents =>
        Path()
          ..moveTo(2, 3.5)
          ..lineTo(14, 3.5)
          ..moveTo(5, 8)
          ..lineTo(14, 8)
          ..moveTo(5, 12.5)
          ..lineTo(14, 12.5),
      // Two sliders.
      Glyph.settings =>
        Path()
          ..moveTo(1.5, 5)
          ..lineTo(8.6, 5)
          ..moveTo(12.4, 5)
          ..lineTo(14.5, 5)
          ..addOval(Rect.fromCircle(center: const Offset(10.5, 5), radius: 1.9))
          ..moveTo(1.5, 11)
          ..lineTo(3.6, 11)
          ..moveTo(7.4, 11)
          ..lineTo(14.5, 11)
          ..addOval(Rect.fromCircle(center: const Offset(5.5, 11), radius: 1.9)),
      Glyph.pages =>
        Path()
          ..addRect(const Rect.fromLTRB(1.8, 3, 8, 13))
          ..addRect(const Rect.fromLTRB(8, 3, 14.2, 13)),
      Glyph.close =>
        Path()
          ..moveTo(3.5, 3.5)
          ..lineTo(12.5, 12.5)
          ..moveTo(12.5, 3.5)
          ..lineTo(3.5, 12.5),
      Glyph.search =>
        Path()
          ..addOval(Rect.fromCircle(center: const Offset(7, 7), radius: 4.6))
          ..moveTo(10.4, 10.4)
          ..lineTo(14, 14),
      Glyph.bookmark || Glyph.bookmarked =>
        Path()
          ..moveTo(4, 2)
          ..lineTo(12, 2)
          ..lineTo(12, 14)
          ..lineTo(8, 10.8)
          ..lineTo(4, 14)
          ..close(),
      // A sheet with a pencil line.
      Glyph.note =>
        Path()
          ..moveTo(2.5, 2.5)
          ..lineTo(13.5, 2.5)
          ..lineTo(13.5, 9.5)
          ..lineTo(9.5, 13.5)
          ..lineTo(2.5, 13.5)
          ..close()
          ..moveTo(9.5, 13.5)
          ..lineTo(9.5, 9.5)
          ..lineTo(13.5, 9.5)
          ..moveTo(5, 6)
          ..lineTo(11, 6),
      // A ribbon and a sheet with a plus: put one here.
      Glyph.bookmarkAdd =>
        Path()
          ..moveTo(8.5, 2)
          ..lineTo(3, 2)
          ..lineTo(3, 14)
          ..lineTo(6.75, 10.8)
          ..lineTo(10.5, 14)
          ..lineTo(10.5, 9)
          ..moveTo(12.5, 1.5)
          ..lineTo(12.5, 6.5)
          ..moveTo(10, 4)
          ..lineTo(15, 4),
      Glyph.noteAdd =>
        Path()
          ..moveTo(7.5, 3)
          ..lineTo(2.5, 3)
          ..lineTo(2.5, 13.5)
          ..lineTo(13, 13.5)
          ..lineTo(13, 8.5)
          ..moveTo(12, 1.5)
          ..lineTo(12, 6.5)
          ..moveTo(9.5, 4)
          ..lineTo(14.5, 4)
          ..moveTo(5, 8)
          ..lineTo(9, 8)
          ..moveTo(5, 10.8)
          ..lineTo(10, 10.8),
      Glyph.back =>
        Path()
          ..moveTo(10.5, 2.5)
          ..lineTo(5, 8)
          ..lineTo(10.5, 13.5),
      Glyph.forward =>
        Path()
          ..moveTo(5.5, 2.5)
          ..lineTo(11, 8)
          ..lineTo(5.5, 13.5),
    };
    if (glyph == Glyph.bookmarked) canvas.drawPath(path, Paint()..color = color);
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_GlyphPainter old) => old.glyph != glyph || old.color != color;
}

/// A button with words: filled for the main action, plain for the rest.
class TextButton extends StatelessWidget {
  const TextButton(this.label, {super.key, required this.onTap, this.isMain = false});
  final String label;
  final VoidCallback onTap;
  final bool isMain;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Semantics(
      button: true,
      child: Hover(
        builder: (context, over) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          // Padding above and below would cut the letters off in a low row.
          child: Container(
            constraints: const BoxConstraints(minHeight: Sizes.tabHeight),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              // The others have a light fill, so that they do not look like loose text.
              color: isMain
                  ? p.ink.withValues(alpha: over ? .85 : 1)
                  : p.ink.withValues(alpha: over ? .13 : .07),
              borderRadius: BorderRadius.circular(Sizes.radius),
            ),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: Text(label, style: TextStyle(color: isMain ? p.page : p.ink)),
            ),
          ),
        ),
      ),
    );
  }
}

/// One choice out of a few, side by side.
class Segments<T> extends StatelessWidget {
  const Segments({
    super.key,
    required this.values,
    required this.value,
    required this.label,
    required this.onPick,
    this.fontOf,
    this.isFitted = false,
    this.height = 28,
  });
  /// Each as wide as its word needs, and not all alike.
  final bool isFitted;
  final double height;
  final List<T> values;
  final T value;
  final String Function(T) label;
  final ValueChanged<T> onPick;
  final String Function(T)? fontOf;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Container(
      height: height,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(color: p.barTrack, borderRadius: BorderRadius.circular(8)),
      child: Row(
        children: [
          for (final v in values)
            Expanded(
              flex: isFitted ? label(v).length + 4 : 1,
              child: Semantics(
                button: true,
                selected: v == value,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onPick(v),
                  child: Container(
                    alignment: Alignment.center,
                    decoration: v == value
                        ? BoxDecoration(color: p.tab, borderRadius: BorderRadius.circular(6))
                        : null,
                    child: Text(
                      label(v),
                      maxLines: 1,
                      style: TextStyle(
                        fontFamily: fontOf?.call(v),
                        fontSize: 12.5,
                        color: v == value ? p.ink : p.quiet,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class Switch extends StatelessWidget {
  const Switch({super.key, required this.isOn, required this.label, required this.onTap});
  final bool isOn;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Semantics(
      toggled: isOn,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: Motion.quick,
          width: 34,
          height: 20,
          padding: const EdgeInsets.all(2),
          alignment: isOn ? Alignment.centerRight : Alignment.centerLeft,
          decoration: BoxDecoration(
            color: isOn ? p.accent : p.barTrack,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Container(
            width: 16,
            height: 16,
            decoration: BoxDecoration(color: p.knob, shape: BoxShape.circle),
          ),
        ),
      ),
    );
  }
}

/// The type of a book's file in a light round frame.
class FormatPill extends StatelessWidget {
  const FormatPill(this.format, {super.key, required this.color, this.fill});
  final String format;
  final Color color;
  final Color? fill;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
    decoration: BoxDecoration(
      color: fill,
      border: Border.all(color: color.withValues(alpha: color.a * .6), width: .8),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      format.toUpperCase(),
      style: TextStyle(fontSize: 9, height: 1.3, letterSpacing: .5, color: color),
    ),
  );
}
