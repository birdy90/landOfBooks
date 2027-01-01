/// A book is dragged from one part of the gallery to another to change how far it was read.
library;

import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../app/app_model.dart';
import '../ui/tokens.dart';
import 'drag.dart';

/// The parts of the gallery, in their order.
enum Shelf {
  started('mark as started'),
  unread('reset progress'),
  finished('mark as read');

  const Shelf(this.does);
  final String does;

  /// Where [entry] lies with the present settings.
  static Shelf of(AppModel app, Entry entry) => app.finishedLast && entry.isFinished
      ? finished
      : app.startedFirst && entry.isStarted && !entry.isFinished
      ? started
      : unread;

  /// Whether the settings part such books from the others at all.
  bool isUsed(AppModel app) => switch (this) {
    Shelf.started => app.startedFirst,
    Shelf.unread => app.startedFirst || app.finishedLast,
    Shelf.finished => app.finishedLast,
  };

  void take(AppModel app, Entry entry) {
    switch (this) {
      case Shelf.started:
        app.markAsStarted(entry);
      case Shelf.finished:
        app.markAsRead(entry);
      case Shelf.unread:
        // A place in the book cannot be had back, so it is not lost to a slip of the hand.
        if (entry.place == (chapter: 0, offset: 0)) {
          unawaited(app.resetProgress(entry));
        } else {
          app.ask((
            title: 'Reset the progress of “${entry.title}”?',
            text: 'The book will open at its start. Bookmarks and notes stay.',
            action: 'Reset Progress',
            run: () => unawaited(app.resetProgress(entry)),
          ));
        }
    }
  }
}

/// Lets a book be dropped on the parts of the gallery, which are the slivers of [parts].
/// A part that is used but has no books gets a place of its own for as long as a book is
/// carried: above or below the list, which does not move for it.
class ShelfDrop extends StatefulWidget {
  const ShelfDrop(this.app, {super.key, required this.parts, required this.present, required this.child});
  final AppModel app;
  final Map<Shelf, GlobalKey> parts;
  final Set<Shelf> present;

  /// The scroll view.
  final Widget child;

  @override
  State<ShelfDrop> createState() => _ShelfDropState();
}

class _ShelfDropState extends State<ShelfDrop> {
  /// The part the carried book is over, when dropping it there would change it.
  Shelf? _over;

  Shelf? _partAt(Offset point) {
    for (final MapEntry(key: shelf, value: key) in widget.parts.entries) {
      final sliver = key.currentContext?.findRenderObject();
      if (sliver is! RenderSliver || !(sliver.geometry?.visible ?? false)) continue;
      final top = MatrixUtils.transformPoint(sliver.getTransformTo(null), Offset.zero);
      final area = top & Size(sliver.constraints.crossAxisExtent, sliver.geometry!.paintExtent);
      if (area.contains(point)) return shelf;
    }
    return null;
  }

  /// Progress is changed one book at a time, not for a carried handful.
  bool _isOne(Object data) =>
      data is Entry && !(widget.app.isPicked(data) && widget.app.picked.length > 1);

  Shelf? _change(Object data, Offset point) {
    if (data is! Entry || !_isOne(data)) return null;
    final shelf = _partAt(point);
    return shelf == null || !shelf.isUsed(widget.app) || shelf == Shelf.of(widget.app, data)
        ? null
        : shelf;
  }

  void _show(Shelf? shelf) {
    if (shelf != _over) setState(() => _over = shelf);
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final carried = DragScroll.carried(context);
    final empty = [
      if (carried is Entry && _isOne(carried))
        for (final shelf in Shelf.values)
          if (shelf.isUsed(app) && !widget.present.contains(shelf) && shelf != Shelf.of(app, carried))
            shelf,
    ];
    final above = [...empty.where((s) => s != Shelf.finished)];
    final below = empty.contains(Shelf.finished);
    final over = carried is Entry ? _over : null;
    return Stack(
      fit: StackFit.expand,
      children: [
        DragTarget<Object>(
          onWillAcceptWithDetails: (d) => d.data is Entry,
          onMove: (d) => _show(_change(d.data, d.offset)),
          onLeave: (_) => _show(null),
          onAcceptWithDetails: (d) {
            _show(null);
            _change(d.data, d.offset)?.take(app, d.data as Entry);
          },
          builder: (context, _, _) => widget.child,
        ),
        if (above.isNotEmpty)
          Positioned(
            top: 12,
            left: 24,
            right: 24,
            child: Row(
              children: [
                for (final (n, shelf) in above.indexed) ...[
                  if (n > 0) const SizedBox(width: 12),
                  Expanded(child: _Place(app, shelf)),
                ],
              ],
            ),
          ),
        if (below) Positioned(bottom: 12, left: 24, right: 24, child: _Place(app, Shelf.finished)),
        if (over != null)
          Positioned(
            bottom: 24,
            left: 0,
            right: 0,
            child: IgnorePointer(child: Center(child: _Pill('Drop to ${over.does}'))),
          ),
      ],
    );
  }
}

/// Stands in for a part that has no books yet.
class _Place extends StatelessWidget {
  const _Place(this.app, this.shelf);
  final AppModel app;
  final Shelf shelf;

  @override
  Widget build(BuildContext context) => DragTarget<Object>(
    onWillAcceptWithDetails: (d) => d.data is Entry,
    onAcceptWithDetails: (d) => shelf.take(app, d.data as Entry),
    builder: (context, waiting, _) {
      final p = Palette.of(context);
      final isOver = waiting.isNotEmpty;
      return Container(
        height: 72,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Color.alphaBlend(isOver ? p.accent.withValues(alpha: .12) : p.hover, p.page),
          borderRadius: BorderRadius.circular(Sizes.floatingRadius),
          border: Border.all(color: isOver ? p.accent : p.line, width: isOver ? 2 : 1),
        ),
        child: Text('Drop here to ${shelf.does}', style: TextStyle(color: p.quiet)),
      );
    },
  );
}

class _Pill extends StatelessWidget {
  const _Pill(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: p.page,
        borderRadius: BorderRadius.circular(Sizes.floatingRadius),
        border: Border.all(color: p.accent),
        boxShadow: [BoxShadow(color: p.shadow, blurRadius: 16, offset: const Offset(0, 4))],
      ),
      child: Text(text),
    );
  }
}
