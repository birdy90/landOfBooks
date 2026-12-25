import 'package:flutter/widgets.dart';

import '../core/desktop.dart';
import '../core/native.dart';
import '../ui/controls.dart';
import '../ui/tokens.dart';

/// The context menu, which on macOS belongs to the system.
class DesktopLayer extends StatelessWidget {
  const DesktopLayer({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final desktop = Native.desktop;
    if (desktop == null) return child;
    return ValueListenableBuilder(
      valueListenable: desktop.menu,
      builder: (context, menu, _) => Stack(
        fit: StackFit.expand,
        children: [
          child,
          if (menu != null) ...[
            // A click anywhere else closes the menu.
            Listener(behavior: HitTestBehavior.opaque, onPointerDown: (_) => desktop.choose(null)),
            CustomSingleChildLayout(
              delegate: _At(menu.at),
              child: _Menu(menu, desktop.choose),
            ),
          ],
        ],
      ),
    );
  }
}

/// Puts the menu at a point, or as near to it as the window allows.
class _At extends SingleChildLayoutDelegate {
  const _At(this.at);
  final Offset at;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size child) => Offset(
    at.dx.clamp(0, size.width - child.width),
    at.dy.clamp(0, size.height - child.height),
  );

  @override
  bool shouldRelayout(_At old) => old.at != at;
}

class _Menu extends StatelessWidget {
  const _Menu(this.menu, this.onChoose);
  final PopUp menu;
  final ValueChanged<int> onChoose;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Floating(
      width: 240,
      padding: const EdgeInsets.all(5),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, title) in menu.titles.indexed)
              if (title == '-')
                Container(
                  height: 1,
                  margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                  color: p.divider,
                )
              else
                Hover(
                  builder: (context, over) => GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => onChoose(i),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: over ? p.hover : null,
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 16,
                            child: Text(menu.checked.contains(i) ? '✓' : ''),
                          ),
                          Expanded(
                            child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}
