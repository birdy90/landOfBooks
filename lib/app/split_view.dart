import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../ui/tokens.dart';
import 'app_model.dart';
import 'sidebar.dart';

/// The open book, or two of them side by side. The sidebar belongs to the one the user
/// is in, and stays at the left edge, so that the pages keep their width.
class SplitView extends StatelessWidget {
  const SplitView(this.app, this.page, {super.key});
  final AppModel app;
  final Widget Function(BookTab tab) page;

  /// Neither half gets narrower than this, as long as the window has room for two.
  static const _least = 280.0, _handle = 9.0;

  @override
  Widget build(BuildContext context) {
    final tabs = app.visible;
    if (tabs.isEmpty) return const SizedBox.shrink();
    final reader = app.active?.reader;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (app.panel case final panel? when reader != null)
          Sidebar(app, reader, panel, key: ObjectKey(reader)),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              // One pane lies in the same stack as two, so that its view stays when the
              // window is split or joined again.
              final isSplit = tabs.length == 2;
              final room = box.maxWidth - 1;
              final least = _least.clamp(0.0, room / 2);
              double clamped(double width) => width.clamp(least, room - least);
              final left = isSplit ? clamped(room * app.sides.share).roundToDouble() : box.maxWidth;
              void drag(Offset at, {bool isKept = false}) {
                final area = context.findRenderObject() as RenderBox;
                app.setShare(clamped(area.globalToLocal(at).dx) / room, isKept: isKept);
              }

              return Stack(
                children: [
                  for (final (i, tab) in tabs.indexed)
                    Positioned(
                      key: ObjectKey(tab),
                      left: i == 0 ? 0 : left + 1,
                      top: 0,
                      bottom: 0,
                      width: i == 0 ? left : box.maxWidth - left - 1,
                      child: _pane(context, tab, isSplit: isSplit),
                    ),
                  if (isSplit) ...[
                    Positioned(
                      left: left,
                      top: 0,
                      bottom: 0,
                      width: 1,
                      child: ColoredBox(color: Palette.of(context).line),
                    ),
                    Positioned(
                      left: left - _handle ~/ 2,
                      top: 0,
                      bottom: 0,
                      width: _handle,
                      child: MouseRegion(
                        cursor: SystemMouseCursors.resizeColumn,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onHorizontalDragUpdate: (d) => drag(d.globalPosition),
                          onHorizontalDragEnd: (d) => drag(d.globalPosition, isKept: true),
                          onDoubleTap: () => app.setShare(.5, isKept: true),
                        ),
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _pane(BuildContext context, BookTab tab, {required bool isSplit}) => Listener(
    onPointerDown: (_) => app.focus(tab),
    // Scrolling counts too: two fingers on the trackpad, or the wheel.
    onPointerPanZoomStart: (_) => app.focus(tab),
    onPointerSignal: (e) {
      if (e is PointerScrollEvent) app.focus(tab);
    },
    child: Stack(
      fit: StackFit.expand,
      children: [
        ClipRect(child: page(tab)),
        // Which half the keys and the menu are for.
        if (isSplit && tab == app.active)
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            height: 2,
            child: IgnorePointer(child: ColoredBox(color: Palette.of(context).accent)),
          ),
      ],
    ),
  );
}
