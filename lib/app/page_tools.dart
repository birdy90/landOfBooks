import 'dart:async';

import 'package:flutter/widgets.dart';

import '../reader/reader.dart';
import '../ui/controls.dart';
import '../ui/tokens.dart';
import 'app_model.dart';

/// Buttons over the top left corner of a page. They are there while the mouse moves, and
/// go when it rests, unless the panel is open.
class PageTools extends StatefulWidget {
  const PageTools(this.app, this.reader, {super.key, required this.child});
  final AppModel app;
  final Reader reader;
  final Widget child;

  @override
  State<PageTools> createState() => _PageToolsState();
}

class _PageToolsState extends State<PageTools> {
  static const _rest = Duration(milliseconds: 2500);

  bool _isShown = false;

  /// The pointer is on a button, so they stay.
  bool _isHeld = false;
  Timer? _hide;

  /// Whether this half of the window had the keyboard when a button was pressed.
  bool _wasFocused = true;

  void _wake() {
    if (!_isShown) setState(() => _isShown = true);
    _hide?.cancel();
    _hide = Timer(_rest, _sleep);
  }

  void _sleep() {
    _hide?.cancel();
    if (mounted && _isShown && !_isHeld) setState(() => _isShown = false);
  }

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  /// With [isKept] they stay while the mouse rests.
  Widget _group(List<Widget> buttons, {bool isKept = false}) => IgnorePointer(
    ignoring: !_isShown && !isKept,
    child: AnimatedOpacity(
      opacity: _isShown || isKept ? 1 : 0,
      duration: Motion.quick,
      child: MouseRegion(
        onEnter: (_) => _isHeld = true,
        onExit: (_) {
          _isHeld = false;
          _wake();
        },
        child: Floating(
          padding: const EdgeInsets.all(3),
          child: Row(mainAxisSize: MainAxisSize.min, children: buttons),
        ),
      ),
    ),
  );

  /// First what opens the panel, in the order of its tabs; then what marks the page.
  Widget _bar(BuildContext context, Reader reader) {
    final app = widget.app;
    final p = Palette.of(context);
    // The sidebar is of one book, also when two are on screen.
    final open = reader == app.active?.reader ? app.panel : null;
    Widget show(SidePanel panel, Glyph glyph, String label) => IconButton(
      glyph,
      label: label,
      selected: open == panel,
      // A press on the other half brings the sidebar over, and does not close it.
      onTap: () => _wasFocused && app.panel == panel
          ? app.showPanel(null)
          // Search also takes the keyboard.
          : panel == SidePanel.search
          ? app.run('find')
          : app.showPanel(panel),
    );
    return _group(isKept: open != null || reader.isNoting, [
      if (open != null)
        IconButton(Glyph.close, label: 'Close sidebar', iconSize: 11, onTap: () => app.showPanel(null)),
      show(SidePanel.contents, Glyph.contents, 'Contents'),
      show(SidePanel.bookmarks, Glyph.bookmark, 'Bookmarks'),
      show(SidePanel.notes, Glyph.note, 'Notes'),
      show(SidePanel.search, Glyph.search, 'Search in the book'),
      Container(width: 1, height: 18, margin: const EdgeInsets.symmetric(horizontal: 6), color: p.divider),
      IconButton(
        reader.bookmarkOnScreen != null ? Glyph.bookmarked : Glyph.bookmarkAdd,
        label: reader.bookmarkOnScreen != null ? 'Remove bookmark' : 'Add bookmark',
        onTap: () => app.run('bookmark'),
      ),
      if (reader.isNoting)
        TextButton(
          reader.isFlow ? 'Cancel Selection' : 'Cancel Note',
          onTap: () => app.run('addNote'),
        )
      else if (reader.canNote)
        IconButton(Glyph.noteAdd, label: 'Add note', onTap: () => app.run('addNote')),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => _wake(),
      onHover: (_) => _wake(),
      onExit: (_) => _sleep(),
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          Positioned(
            left: 10,
            top: 10,
            // Runs before the pane takes the focus.
            child: Listener(
              onPointerDown: (_) => _wasFocused = widget.reader == widget.app.active?.reader,
              child: ListenableBuilder(
                listenable: widget.reader,
                builder: (context, _) => _bar(context, widget.reader),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
