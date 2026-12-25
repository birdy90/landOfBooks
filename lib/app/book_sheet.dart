import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../gallery/gallery.dart';
import '../ui/controls.dart';
import '../ui/tokens.dart';
import 'app_model.dart';

/// Changes the title and the cover of a book. A cover changes at once, the title when the
/// sheet is closed with Done or Return.
class BookSheet extends StatefulWidget {
  const BookSheet(this.app, this.entry, {super.key});
  final AppModel app;
  final Entry entry;

  @override
  State<BookSheet> createState() => _BookSheetState();
}

class _BookSheetState extends State<BookSheet> {
  late final _text = TextEditingController(text: widget.entry.title);
  late final _focus = FocusNode(onKeyEvent: _onKey);
  final _field = GlobalKey<EditableTextState>();

  AppModel get app => widget.app;
  Entry get entry => widget.entry;

  /// The book has a cover of its own, as far as is known by now.
  bool _hasOwn = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      app.setTyping(this, true);
      _focus.requestFocus();
      app.hasOwnCover(entry).then((has) {
        if (mounted) setState(() => _hasOwn = has);
      });
    });
  }

  @override
  void dispose() {
    // After this frame: it moves the focus and tells the menu.
    WidgetsBinding.instance.addPostFrameCallback((_) => app.setTyping(this, false));
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent || e.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    app.edit(null);
    return KeyEventResult.handled;
  }

  void _done() {
    app.rename(entry, _text.text);
    app.edit(null);
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final label = TextStyle(fontSize: 11, color: p.quiet);
    return Positioned.fill(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => app.edit(null),
        child: ColoredBox(
          color: p.veil,
          child: Center(
            child: GestureDetector(
              onTap: () {},
              child: Appear(
                child: Floating(
                  width: 500,
                  padding: Sizes.sheet,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _preview(),
                      const SizedBox(width: 20),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Title', style: label),
                            const SizedBox(height: 6),
                            _titleField(p),
                            const SizedBox(height: 16),
                            Text('Cover color', style: label),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                for (var i = 1; i <= CoverColors.all.length; i++) _swatch(p, i),
                              ],
                            ),
                            const SizedBox(height: 14),
                            Wrap(
                              spacing: 4,
                              children: [
                                TextButton('Choose Image…', onTap: () => app.chooseCover(entry)),
                              ],
                            ),
                            const SizedBox(height: 14),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                TextButton('Done', isMain: true, onTap: _done),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The cover with what can be done to its picture on it, and the way back under it.
  Widget _preview() {
    final isChanged = entry.cover == Cover.chosen || entry.coverColor != 0;
    return SizedBox(
      width: Sizes.coverWidth,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Stack(
            children: [
              BookCover(app, entry),
              if (entry.hasPicture && entry.coverColor == 0)
                Positioned(
                  top: 6,
                  right: 6,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _OnCover(Glyph.rotate, 'Rotate', () => app.turnCover(entry)),
                      const SizedBox(width: 6),
                      _OnCover(
                        Glyph.trash,
                        'Remove Image',
                        () => app.setCoverColor(entry, CoverColors.noPicture),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          if (_hasOwn && isChanged) ...[
            const SizedBox(height: 8),
            TextButton('Set Original Cover', onTap: () => app.originalCover(entry)),
          ],
        ],
      ),
    );
  }

  Widget _titleField(Palette p) => MouseRegion(
    cursor: SystemMouseCursors.text,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (d) {
        _focus.requestFocus();
        _field.currentState?.renderEditable.selectPositionAt(
          from: d.globalPosition,
          cause: SelectionChangedCause.tap,
        );
      },
      child: Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        alignment: Alignment.centerLeft,
        decoration: BoxDecoration(
          border: Border.all(color: p.line),
          borderRadius: BorderRadius.circular(Sizes.radius),
        ),
        child: EditableText(
          key: _field,
          controller: _text,
          focusNode: _focus,
          rendererIgnoresPointer: true,
          style: TextStyle(fontFamily: uiFont, fontSize: 13, color: p.ink),
          cursorColor: p.accent,
          backgroundCursorColor: p.faint,
          selectionColor: p.selection,
          onSubmitted: (_) => _done(),
        ),
      ),
    ),
  );

  Widget _swatch(Palette p, int color) => Semantics(
    button: true,
    selected: entry.coverColor == color,
    label: 'Cover color $color',
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => app.setCoverColor(entry, color),
      child: Container(
        width: 24,
        height: 32,
        decoration: BoxDecoration(
          color: CoverColors.all[color - 1],
          borderRadius: BorderRadius.circular(4),
          border: Border.all(
            color: entry.coverColor == color ? p.accent : p.coverEdge,
            width: entry.coverColor == color ? 2 : .5,
          ),
        ),
      ),
    ),
  );
}

/// A round button over a picture of any color.
class _OnCover extends StatelessWidget {
  const _OnCover(this.glyph, this.label, this.onTap);
  final Glyph glyph;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    child: Hover(
      builder: (context, over) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          width: 26,
          height: 26,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Color(over ? 0xE6000000 : 0x99000000),
            shape: BoxShape.circle,
          ),
          child: GlyphIcon(glyph, color: CoverColors.ink, size: 14),
        ),
      ),
    ),
  );
}
