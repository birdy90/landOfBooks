/// Picking several books of the gallery, and what is done with them.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../app/app_model.dart';
import '../app/group_actions.dart';
import '../ui/controls.dart';
import '../ui/tokens.dart';

/// A click on a book of the gallery: it opens, unless books are being picked. [order] is
/// the books as they lie on screen.
void clickBook(AppModel app, Entry entry, List<Entry> order) {
  final keys = HardwareKeyboard.instance;
  if (keys.isShiftPressed) {
    app.pickRange(entry, order);
  } else if (app.isPicking || (Platform.isMacOS ? keys.isMetaPressed : keys.isControlPressed)) {
    app.togglePick(entry);
  } else {
    unawaited(app.openBook(entry));
  }
}

/// The circle in the corner of a cover that picks its book. It shows under the pointer,
/// and on every book once one is picked. [order] is the books as they lie on screen.
class PickMark extends StatelessWidget {
  const PickMark(this.app, this.entry, {super.key, required this.order, required this.child});
  final AppModel app;
  final Entry entry;
  final List<Entry> order;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final isOn = app.isPicked(entry);
    // The cover is scaled with the gallery; the circle keeps its size.
    final back = 1 / app.galleryScale;
    return Hover(
      builder: (context, over) => Stack(
        children: [
          child,
          if (isOn)
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: p.accent.withValues(alpha: .18),
                    border: Border.all(color: p.accent, width: 3 * back),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
            ),
          Positioned(
            top: 0,
            left: 0,
            child: Transform.scale(
              scale: back,
              alignment: Alignment.topLeft,
              // Kept in the tree, so that VoiceOver finds it.
              child: Opacity(
                opacity: over || app.isPicking ? 1 : 0,
                alwaysIncludeSemantics: true,
                child: Semantics(
                  button: true,
                  checked: isOn,
                  label: 'Select ${entry.title}',
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => HardwareKeyboard.instance.isShiftPressed
                        ? app.pickRange(entry, order)
                        : app.togglePick(entry),
                    child: Padding(
                      // A larger target than the circle.
                      padding: const EdgeInsets.all(7),
                      child: Container(
                        width: 22,
                        height: 22,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: isOn ? p.accent : const Color(0x66000000),
                          border: Border.all(color: const Color(0xFFFFFFFF), width: 1.5),
                        ),
                        child: isOn ? const CustomPaint(size: Size(10, 8), painter: _Tick()) : null,
                      ),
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

class _Tick extends CustomPainter {
  const _Tick();

  @override
  void paint(Canvas canvas, Size size) => canvas.drawPath(
    Path()
      ..moveTo(0, size.height * .55)
      ..lineTo(size.width * .35, size.height)
      ..lineTo(size.width, 0),
    Paint()
      ..color = const Color(0xFFFFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2,
  );

  @override
  bool shouldRepaint(_Tick old) => false;
}

/// Lies over the foot of the gallery while books are being picked. [all] is every book on
/// screen.
class PickBar extends StatelessWidget {
  const PickBar(this.app, this.all, {super.key});
  final AppModel app;
  final List<Entry> all;

  @override
  Widget build(BuildContext context) {
    final count = app.picked.length;
    return Floating(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(count == 1 ? '1 book picked' : '$count books picked'),
          if (count < all.length) TextButton('Pick All', onTap: () => app.pick(all)),
          if (count > 0) ...[
            Builder(
              builder: (context) => TextButton(
                'Move to Group…',
                onTap: () {
                  final box = context.findRenderObject()! as RenderBox;
                  unawaited(showMoveToMenu(app, app.picked, box.localToGlobal(Offset.zero)));
                },
              ),
            ),
            TextButton('Remove from Library', onTap: () => unawaited(app.removePicked())),
          ],
          TextButton('Done', onTap: app.stopPicking),
        ],
      ),
    );
  }
}
