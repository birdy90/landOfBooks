import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../app/app_model.dart';
import '../core/rust/store.dart' show Mark;
import '../ui/controls.dart';
import '../ui/tokens.dart';
import 'reader.dart';

/// The signs of the notes over a page, and the note that is open.
class NoteLayer extends StatelessWidget {
  const NoteLayer(this.app, this.reader, {super.key});
  final AppModel app;
  final Reader reader;

  static const _bubble = 26.0, _width = 270.0, _height = 190.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => ListenableBuilder(
      listenable: Listenable.merge([app, reader]),
      builder: (context, _) {
        final shown = <(Mark, Offset)>[
          for (final m in reader.marks)
            if (m.kind == MarkKind.note)
              if (reader.bubbleOf(m) case final at?) (m, at),
        ];
        // A book that is on screen twice opens its note where the user is.
        final open = reader == app.active?.reader
            ? shown.where((s) => s.$1.id == app.openNote?.id).firstOrNull
            : null;
        double inside(double v, double room) => v.clamp(8, math.max(room - 8, 8));
        final accent = Palette.of(context).accent;
        Widget outline(Rect area) => Positioned.fromRect(
          rect: area,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: accent.withValues(alpha: .08),
                border: Border.all(color: accent.withValues(alpha: .7), width: 1.5),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ),
        );
        return Stack(
          children: [
            for (final (m, _) in shown)
              if (reader.areaOf(m) case final area?) outline(area),
            if (reader.drawnArea case final area?) outline(area),
            for (final (m, at) in shown)
              Positioned(
                left: at.dx - _bubble / 2,
                top: at.dy - _bubble / 2,
                child: _Bubble(m, () => app.openNote?.id == m.id ? app.closeMark() : app.openMark(m)),
              ),
            if (open case (final m, final at)?)
              Positioned(
                left: inside(at.dx - _width / 2, box.maxWidth - _width),
                // Under the sign, or above it near the bottom.
                top: at.dy + _height + 24 < box.maxHeight ? at.dy + 18 : null,
                bottom: at.dy + _height + 24 < box.maxHeight
                    ? null
                    : inside(box.maxHeight - at.dy + 18, box.maxHeight - _height),
                width: _width,
                child: _Editor(app, m, key: ValueKey(m.id)),
              ),
          ],
        );
      },
    ),
  );
}

class _Bubble extends StatelessWidget {
  const _Bubble(this.note, this.onTap);
  final Mark note;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Semantics(
      button: true,
      label: note.body.isEmpty ? 'Note' : note.body,
      child: Hover(
        cursor: SystemMouseCursors.click,
        builder: (context, over) => GestureDetector(
          onTap: onTap,
          child: Container(
            width: NoteLayer._bubble,
            height: NoteLayer._bubble,
            alignment: Alignment.center,
            // Half transparent, so that the page shows through.
            decoration: BoxDecoration(
              color: p.accent.withValues(alpha: over ? .85 : .5),
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(13),
                topRight: Radius.circular(13),
                bottomRight: Radius.circular(13),
                bottomLeft: Radius.circular(3),
              ),
            ),
            child: const GlyphIcon(Glyph.note, color: Color(0xFFFFFFFF), size: 13),
          ),
        ),
      ),
    );
  }
}

class _Editor extends StatelessWidget {
  const _Editor(this.app, this.note, {super.key});
  final AppModel app;
  final Mark note;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Appear(
      child: Floating(
        padding: const EdgeInsets.all(10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (note.quote.isNotEmpty) ...[
              Text(
                '“${note.quote}”',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, color: p.quiet),
              ),
              const SizedBox(height: 8),
            ],
            Field(
              hint: 'Write a note…',
              initial: note.body,
              lines: 4,
              autofocus: true,
              onTyping: app.setTyping,
              onChanged: (text) => app.setNoteText(note, text),
              onEscape: app.closeMark,
              onDone: app.closeMark,
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                TextButton('Delete', onTap: () => unawaited(app.removeMark(note))),
                TextButton('Done', isMain: true, onTap: app.closeMark),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
