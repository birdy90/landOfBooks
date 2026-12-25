import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../ui/controls.dart';
import '../ui/tokens.dart';
import 'flow_layout.dart';
import 'flow_reader.dart';
import 'reader.dart';

/// A footnote next to its link. A click elsewhere, Esc or a turned page closes it.
class NotePopover extends StatelessWidget {
  const NotePopover(this.reader, {super.key});
  final FlowReader reader;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: reader,
    builder: (context, _) => switch (reader.note) {
      final note? => Appear(key: ObjectKey(note.content), child: _Note(reader, note)),
      null => const SizedBox.shrink(),
    },
  );
}

class _Note extends StatefulWidget {
  const _Note(this.reader, this.note);
  final FlowReader reader;
  final OpenNote note;

  @override
  State<_Note> createState() => _NoteState();
}

class _NoteState extends State<_Note> {
  static const _width = 380.0, _side = 16.0, _footer = 34.0;
  FlowLayout? _layout;

  @override
  void dispose() {
    _layout?.dispose();
    super.dispose();
  }

  /// All the text on one page of any height.
  FlowLayout _set(double width) {
    final style = widget.reader.noteStyle(width, 100000);
    if (_layout?.style == style) return _layout!;
    _layout?.dispose();
    return _layout = FlowLayout(widget.note.content, style);
  }

  void _tap(Offset at) {
    final run = _layout!.pages.first.linkAt(at);
    if (run != null) widget.reader.follow(run, widget.note.chapter, null);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final p = Palette.of(context), note = widget.note;
      final width = math.min(_width, box.maxWidth - 24);
      final page = _set(width - _side * 2).pages.first;
      final text = [
        ...page.slices.map((s) => s.top + s.height),
        ...page.boxes.map((b) => b.rect.bottom),
      ].fold(0.0, math.max);
      final below = box.maxHeight - note.at.bottom - 18, above = note.at.top - 18;
      final wanted = text + _side * 2 + _footer;
      final isBelow = below >= wanted || below >= above;
      final height = math.min(wanted, math.max(isBelow ? below : above, 80.0));
      return Stack(
        children: [
          Positioned(
            left: (note.at.center.dx - width / 2).clamp(
              12,
              math.max(12, box.maxWidth - width - 12),
            ),
            top: isBelow ? note.at.bottom + 6 : note.at.top - 6 - height,
            width: width,
            height: height,
            child: Floating(
              child: Column(
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(_side),
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTapUp: (d) => _tap(d.localPosition),
                        child: CustomPaint(
                          size: Size(width - _side * 2, text),
                          painter: _NotePainter(_layout!, p),
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    height: _footer,
                    child: Align(
                      alignment: Alignment.topRight,
                      child: Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: TextButton(
                          'Go to Note',
                          onTap: () => widget.reader.jump(widget.reader.chapter, note.href),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    },
  );
}

class _NotePainter extends CustomPainter {
  const _NotePainter(this.layout, this.palette);
  final FlowLayout layout;
  final Palette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final page = layout.pages.first;
    for (final box in page.boxes) {
      paintBox(canvas, box, palette, layout.style.fontSize);
    }
    for (final s in page.slices) {
      s.paint(canvas, const {}, 1, layout.style);
    }
  }

  @override
  bool shouldRepaint(_NotePainter old) => old.layout != layout || old.palette != palette;
}
