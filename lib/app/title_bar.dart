import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../core/native.dart';
import '../ui/controls.dart';
import '../ui/tokens.dart';
import 'app_model.dart';
import 'book_menu.dart';

/// Tabs next to the traffic lights: home, settings, the open books and a plus.
class TitleBar extends StatelessWidget {
  const TitleBar(this.app, {super.key});
  final AppModel app;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final lights = app.titleBar.lights;
    return Container(
      height: app.titleBar.height,
      decoration: BoxDecoration(
        color: p.chrome,
        border: Border(bottom: BorderSide(color: p.line, width: .5)),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final left = lights + 14;
          final start = left + (_button + _gap) * 2;
          const margin = 8.0;
          final strip = math.max(box.maxWidth - start - margin, 0.0);
          // Leave some empty title bar to grab the window by.
          final room = math.max(strip - _button - _gap - 48, 0.0);
          final widths = _widths(app.tabs, room);
          double total(bool isRight) => [
            for (final (i, t) in app.tabs.indexed)
              if (t.isRight == isRight) widths[i],
          ].fold(0.0, (a, w) => a + w);
          final rightWidth = total(true);
          final leftEnd = start + total(false) + _gap + _button;
          Native.setTitleBarControls([
            (left, leftEnd),
            if (rightWidth > 0) (box.maxWidth - margin - rightWidth, box.maxWidth - margin),
          ]);
          return Padding(
            padding: EdgeInsets.only(left: left, right: margin),
            child: Row(
              children: [
                IconButton(
                  Glyph.home,
                  label: 'Home',
                  size: const Size(_button, Sizes.tabHeight),
                  selected: app.active == null,
                  onTap: app.goHome,
                ),
                const SizedBox(width: _gap),
                IconButton(
                  Glyph.settings,
                  label: 'Settings',
                  size: const Size(_button, Sizes.tabHeight),
                  selected: app.hasSettings,
                  onTap: () => app.run('settings'),
                ),
                const SizedBox(width: _gap),
                Expanded(
                  child: ClipRect(
                    child: SizedBox(
                      height: Sizes.tabHeight + 4,
                      child: _Tabs(app, widths, strip),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

const _button = 32.0, _gap = 4.0;

/// Each tab as wide as its title, within limits. When that is too much, the widest ones
/// give way first.
List<double> _widths(List<BookTab> tabs, double room) {
  final wanted = [
    for (final t in tabs)
      (_titleWidth(t.entry.title) + _TabFace.around).clamp(Sizes.tabMinFit, Sizes.tabMaxWidth),
  ];
  var cap = Sizes.tabMaxWidth, left = room;
  for (final (i, w) in ([...wanted]..sort()).indexed) {
    final share = left / (wanted.length - i);
    if (w > share) {
      cap = share;
      break;
    }
    left -= w;
  }
  return [for (final w in wanted) math.max(math.min(w, cap), Sizes.tabMinWidth)];
}

double _titleWidth(String title) {
  final p = TextPainter(
    text: TextSpan(
      text: title,
      style: TextStyle(fontFamily: uiFont, fontSize: 12),
    ),
    maxLines: 1,
    textDirection: TextDirection.ltr,
  )..layout();
  final width = p.width.ceilToDouble();
  p.dispose();
  return width;
}

/// The tabs of the left side, the plus after them, and the tabs of the right side at
/// the far end. A tab dragged past the middle of the free space changes its side.
class _Tabs extends StatefulWidget {
  const _Tabs(this.app, this.widths, this.room);
  final AppModel app;

  /// Of the tabs, in their order.
  final List<double> widths;
  final double room;

  @override
  State<_Tabs> createState() => _TabsState();
}

class _TabsState extends State<_Tabs> {
  BookTab? _dragged;

  /// Left edge of the dragged tab.
  double _at = 0;

  double _width(BookTab tab) => widget.widths[widget.app.tabs.indexOf(tab)];

  List<BookTab> _side(bool isRight) => [
    for (final t in widget.app.tabs)
      if (t.isRight == isRight) t,
  ];

  double _total(Iterable<BookTab> tabs) => tabs.fold(0.0, (a, t) => a + _width(t));

  /// Where a tab begins.
  double _left(BookTab tab) {
    final side = _side(tab.isRight);
    final start = tab.isRight ? widget.room - _total(side) : 0.0;
    return start + _total(side.take(side.indexOf(tab)));
  }

  /// Whether the dragged tab, let go now, ends up on the right.
  bool _isOverRight(BookTab tab) {
    final own = _width(tab), middle = _at + own / 2, room = widget.room;
    final left = [..._side(false)]..remove(tab), right = [..._side(true)]..remove(tab);
    final leftEnd = _total(left), rightStart = room - _total(right);
    final double border;
    if (tab.isRight) {
      border = left.isEmpty
          ? math.max(math.min(room / 2, rightStart - 60), own)
          : (leftEnd + rightStart) / 2;
    } else {
      border = right.isEmpty
          ? math.min(math.max(room / 2, leftEnd + 60), room - own)
          : (leftEnd + rightStart) / 2;
    }
    return middle > border;
  }

  /// The place in its side that a tab at [_at] has: before the first one whose middle is
  /// further right than its own.
  int _place(BookTab tab, bool isRight) {
    final others = [..._side(isRight)]..remove(tab);
    var x = isRight ? widget.room - _total(others) - _width(tab) : 0.0;
    var to = 0;
    for (final t in others) {
      if (x + _width(t) / 2 > _at) break;
      x += _width(t);
      to++;
    }
    return to;
  }

  void _drag(BookTab tab, double by) {
    setState(() => _at = (_at + by).clamp(0, math.max(widget.room - _width(tab), 0)));
    // The other side waits for the tab to be let go, so that no page is set in passing.
    if (_isOverRight(tab) != tab.isRight) return;
    final others = [..._side(tab.isRight)]..remove(tab);
    if (others.isEmpty) return;
    final tabs = [...widget.app.tabs]..remove(tab);
    final at = _place(tab, tab.isRight);
    widget.app.moveTab(
      tab,
      at < others.length ? tabs.indexOf(others[at]) : tabs.indexOf(others.last) + 1,
    );
  }

  void _drop(BookTab tab) {
    final isRight = _isOverRight(tab);
    final at = _place(tab, isRight);
    setState(() => _dragged = null);
    if (isRight != tab.isRight) widget.app.moveToSide(tab, isRight: isRight, at: at);
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app, tabs = app.tabs, shown = app.visible;
    // The dragged tab is painted last, on top.
    final order = [...tabs.where((t) => t != _dragged), ...tabs.where((t) => t == _dragged)];
    return Stack(
      children: [
        AnimatedPositioned(
          key: const ValueKey('plus'),
          duration: Motion.move,
          curve: Motion.curve,
          left: _total(_side(false)) + _gap,
          top: 2,
          width: _button,
          height: Sizes.tabHeight,
          child: IconButton(
            Glyph.plus,
            label: 'New tab',
            size: const Size(_button, Sizes.tabHeight),
            iconSize: 13,
            onTap: app.goHome,
          ),
        ),
        for (final tab in order)
          AnimatedPositioned(
            key: ObjectKey(tab),
            duration: tab == _dragged ? Duration.zero : Motion.move,
            curve: Motion.curve,
            left: tab == _dragged ? _at : _left(tab),
            top: 2,
            width: _width(tab),
            height: Sizes.tabHeight,
            child: GestureDetector(
              dragStartBehavior: DragStartBehavior.down,
              onTapDown: (_) => app.select(tab),
              onSecondaryTapUp: (d) =>
                  showBookMenu(app, tab.entry, d.globalPosition, tab: tab),
              onTertiaryTapUp: (_) => app.close(tab),
              onHorizontalDragStart: (_) => setState(() {
                _at = _left(tab);
                _dragged = tab;
                app.select(tab);
              }),
              onHorizontalDragUpdate: (d) => _drag(tab, d.delta.dx),
              onHorizontalDragEnd: (_) => _drop(tab),
              onHorizontalDragCancel: () => setState(() => _dragged = null),
              child: _TabFace(
                title: tab.entry.title,
                isActive: tab == app.active,
                isShown: shown.contains(tab),
                isNarrow: _width(tab) < 76,
                onClose: () => app.close(tab),
                onMenu: (at) => showBookMenu(app, tab.entry, at, tab: tab),
              ),
            ),
          ),
      ],
    );
  }
}

class _TabFace extends StatelessWidget {
  const _TabFace({
    required this.title,
    required this.isActive,
    required this.isShown,
    required this.isNarrow,
    required this.onClose,
    required this.onMenu,
  });
  final String title;
  final bool isActive;

  /// On screen on the other half of the window.
  final bool isShown;
  final bool isNarrow;
  final VoidCallback onClose;
  final ValueChanged<Offset> onMenu;

  /// What a tab needs besides its title: margins, padding and the two buttons.
  static const around = 4.0 + 11 + 4 + 22 + 20 + 4;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Hover(
      builder: (context, over) {
        final showClose = isActive ? !isNarrow || over : over;
        return Container(
          margin: const EdgeInsets.symmetric(horizontal: 2),
          padding: const EdgeInsets.only(left: 11, right: 4),
          decoration: BoxDecoration(
            color: isActive
                ? p.tab
                : over || isShown
                ? p.hover
                : null,
            borderRadius: BorderRadius.circular(Sizes.radius),
            boxShadow: isActive
                ? [BoxShadow(color: p.shadow, blurRadius: 2, offset: const Offset(0, .5))]
                : null,
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.fade,
                  style: TextStyle(fontSize: 12, color: isActive ? p.ink : p.quiet),
                ),
              ),
              if (showClose && !isNarrow) MenuButton(onOpen: onMenu),
              if (showClose)
                IconButton(
                  Glyph.close,
                  label: 'Close tab',
                  size: const Size(20, 20),
                  iconSize: 9,
                  onTap: onClose,
                ),
            ],
          ),
        );
      },
    );
  }
}
