import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../app/app_model.dart';
import '../ui/controls.dart';
import '../ui/tokens.dart';
import 'paged_reader.dart';
import 'reader.dart';

/// Puts a floating bar over the bottom of the page. It shows up when the pointer comes
/// near, and stays while it is in use.
class PageBar extends StatefulWidget {
  const PageBar(this.app, this.reader, {super.key, required this.child});
  final AppModel app;
  final Reader reader;
  final Widget child;

  @override
  State<PageBar> createState() => PageBarState();
}

class PageBarState extends State<PageBar> {
  static const _reach = 84.0;

  bool isShown = false;
  bool _isTyping = false;

  /// The page under the slider's knob while it is dragged.
  int? _aim;
  Timer? _hide;

  /// While the zoom is dragged by its number: the zoom it began with and the way since.
  ({double zoom, double way})? _zooming;

  Reader get reader => widget.reader;

  void _onHover(PointerEvent e, double height) {
    if (e.localPosition.dy > height - _reach) {
      _hide?.cancel();
      _hide = null;
      if (!isShown) setState(() => isShown = true);
    } else {
      _hideSoon();
    }
  }

  void _hideSoon() {
    if (!isShown || _hide != null) return;
    _hide = Timer(const Duration(milliseconds: 500), () {
      _hide = null;
      if (mounted && !_isTyping && _aim == null && _zooming == null) setState(() => isShown = false);
    });
  }

  void _setTyping(bool to) {
    setState(() => _isTyping = to);
    widget.app.setTyping(this, to);
    if (!to) _hideSoon();
  }

  /// A drag that begins on the number changes the zoom as smoothly as a slider would.
  Widget _zoomNumber(Palette p) {
    // The bar stays; the next move of the mouse says whether it is still wanted.
    void end() => _zooming = null;

    return MouseRegion(
      cursor: SystemMouseCursors.resizeLeftRight,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: DragStartBehavior.down,
        onTap: () => reader.zoomStep(0),
        onHorizontalDragStart: (_) => _zooming = (zoom: reader.look.zoom, way: 0),
        onHorizontalDragUpdate: (d) {
          final now = _zooming;
          if (now == null) return;
          final way = now.way + d.delta.dx;
          _zooming = (zoom: now.zoom, way: way);
          // Twice as large for each 140 points to the right.
          reader.zoomTo(now.zoom * math.exp(way / 200));
        },
        onHorizontalDragEnd: (_) => end(),
        onHorizontalDragCancel: end,
        child: SizedBox(
          width: 42,
          height: 28,
          child: Center(
            child: Text(reader.zoomLabel, style: TextStyle(fontSize: 12, color: p.quiet)),
          ),
        ),
      ),
    );
  }

  /// One button for each way to show the pages, the current one raised, and a switch
  /// for the first page.
  List<Widget> _layouts(Palette p) {
    final look = reader.look;
    // Null while the pages are one long strip.
    final shown = look.scroll ? null : reader.spread;
    Widget button(Glyph glyph, String label, bool isOn, VoidCallback onTap) =>
        IconButton(glyph, label: label, size: const Size(28, 26), selected: isOn, onTap: onTap);
    Widget track(Color color, List<Widget> buttons) => Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(Sizes.radius + 2),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: buttons),
    );
    // Dimmed and dead with another layout, and in its place so that the bar stays put.
    final hasCover = shown == Spread.two;
    final isAlone = hasCover && look.coverAlone;
    return [
      track(p.hover, [
        button(Glyph.onePage, 'One Page', shown == Spread.one, () => reader.setPages(spread: Spread.one)),
        button(Glyph.twoPages, 'Two Pages', shown == Spread.two, () => reader.setPages(spread: Spread.two)),
        button(
          Glyph.pagesAuto,
          'Pages by Window Width',
          shown == Spread.auto,
          () => reader.setPages(spread: Spread.auto),
        ),
        button(Glyph.scroll, 'Continuous Scroll', look.scroll, () => reader.setPages(scroll: true)),
      ]),
      const SizedBox(width: 6),
      // Alone it has no track to stand out from, so it gets one when it is on.
      IgnorePointer(
        ignoring: !hasCover,
        child: Opacity(
          opacity: hasCover ? 1 : .3,
          child: track(isAlone ? p.hover : const Color(0x00000000), [
            button(
              isAlone ? Glyph.firstAlone : Glyph.firstWithOthers,
              'First Page Alone',
              isAlone,
              () => reader.setPages(coverAlone: !look.coverAlone),
            ),
          ]),
        ),
      ),
    ];
  }

  @override
  void didUpdateWidget(PageBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reader != reader) _aim = null;
  }

  @override
  void dispose() {
    _hide?.cancel();
    if (_isTyping) widget.app.setTyping(this, false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => MouseRegion(
      onEnter: (e) => _onHover(e, box.maxHeight),
      onHover: (e) => _onHover(e, box.maxHeight),
      onExit: (_) => _hideSoon(),
      child: Stack(
        children: [
          Positioned.fill(child: widget.child),
          Positioned(
            left: 12,
            right: 12,
            bottom: 10,
            child: Center(
              child: IgnorePointer(
                ignoring: !isShown,
                child: AnimatedOpacity(
                  opacity: isShown ? 1 : 0,
                  duration: Motion.quick,
                  // Half of a split window can be narrower than the bar.
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: _bar(context, box.maxWidth),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _bar(BuildContext context, double room) {
    final p = Palette.of(context);
    const button = Size(30, 28);
    return Floating(
      height: 42,
      padding: const EdgeInsets.symmetric(horizontal: 7),
      child: ListenableBuilder(
        listenable: reader,
        builder: (context, _) {
          final aim = _aim ?? reader.globalPage;
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(width: 8),
              PageSlider(
                width: ((room - 480) / 3).clamp(60, 107),
                page: aim,
                count: reader.pageCount,
                onDrag: (page) => setState(() => _aim = page),
                onDone: () {
                  final to = _aim;
                  setState(() => _aim = null);
                  if (to != null) reader.goToPage(to);
                  _hideSoon();
                },
              ),
              const SizedBox(width: 10),
              PageField(
                page: aim,
                count: reader.pageCount,
                isExact: reader.isCounted,
                isTyping: _isTyping,
                onTyping: _setTyping,
                onGo: reader.goToPage,
              ),
              const SizedBox(width: 10),
              IconButton(
                Glyph.minus,
                label: 'Zoom out',
                size: button,
                iconSize: 12,
                onTap: () => reader.zoomStep(-1),
              ),
              _zoomNumber(p),
              IconButton(
                Glyph.plus,
                label: 'Zoom in',
                size: button,
                iconSize: 12,
                onTap: () => reader.zoomStep(1),
              ),
              // Text has its own width; only pages can be made to fill the window.
              if (reader case final PagedReader pages)
                IconButton(
                  Glyph.fitWidth,
                  label: 'Fit to Window Width',
                  size: button,
                  onTap: pages.fitWidth,
                ),
              const SizedBox(width: 4),
              ..._layouts(p),
            ],
          );
        },
      ),
    );
  }
}

class PageSlider extends StatelessWidget {
  const PageSlider({
    super.key,
    required this.width,
    required this.page,
    required this.count,
    required this.onDrag,
    required this.onDone,
    this.label = 'Page',
  });
  final String label;
  final double width;
  final int page;
  final int count;
  final ValueChanged<int> onDrag;
  final VoidCallback onDone;

  static const _knob = 12.0, _track = 3.0;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final room = width - _knob;
    final at = count < 2 ? 0.0 : room * page / (count - 1);
    void aim(Offset local) {
      final share = ((local.dx - _knob / 2) / room).clamp(0.0, 1.0);
      onDrag((share * (count - 1)).round());
    }

    Widget bar(double length, Color color) => Container(
      margin: const EdgeInsets.symmetric(horizontal: _knob / 2),
      width: length,
      height: _track,
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(_track / 2)),
    );
    return Semantics(
      slider: true,
      label: label,
      value: '${page + 1}',
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) => aim(e.localPosition),
        onPointerMove: (e) => aim(e.localPosition),
        onPointerUp: (_) => onDone(),
        onPointerCancel: (_) => onDone(),
        child: SizedBox(
          width: width,
          height: 28,
          child: Stack(
            alignment: Alignment.centerLeft,
            children: [
              bar(room, p.barTrack),
              bar(at, p.barFill),
              Positioned(
                left: at,
                child: Container(
                  width: _knob,
                  height: _knob,
                  decoration: BoxDecoration(color: p.ink, shape: BoxShape.circle),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "12 of 312". A click on it lets the user type a page.
class PageField extends StatefulWidget {
  const PageField({
    super.key,
    required this.page,
    required this.count,
    this.isExact = true,
    required this.isTyping,
    required this.onTyping,
    required this.onGo,
  });
  final int page;
  final int count;
  final bool isExact;
  final bool isTyping;
  final ValueChanged<bool> onTyping;
  final ValueChanged<int> onGo;

  @override
  State<PageField> createState() => _PageFieldState();
}

class _PageFieldState extends State<PageField> {
  final _text = TextEditingController();
  late final _focus = FocusNode(onKeyEvent: _onKey)..addListener(_onFocus);

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent || e.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    _stop();
    return KeyEventResult.handled;
  }

  void _start() {
    _text.text = '${widget.page + 1}';
    _text.selection = TextSelection(baseOffset: 0, extentOffset: _text.text.length);
    widget.onTyping(true);
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  void _stop() => _focus.unfocus();

  void _onFocus() {
    if (!_focus.hasFocus && widget.isTyping) widget.onTyping(false);
  }

  void _go(String text) {
    final page = int.tryParse(text);
    if (page != null) widget.onGo(page.clamp(1, widget.count) - 1);
    _stop();
  }

  @override
  void dispose() {
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final style = TextStyle(fontFamily: uiFont, fontSize: 12, color: p.ink);
    // Room for the longest number, so that the bar does not change its width.
    final digits = '${widget.count}'.length;
    final width = 14 + digits * 8.0;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.isTyping ? null : _start,
          child: Hover(
            cursor: SystemMouseCursors.text,
            builder: (context, over) => Container(
              width: width,
              height: 24,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: over || widget.isTyping ? p.hover : null,
                border: Border.all(
                  color: widget.isTyping ? p.accent : p.accent.withValues(alpha: 0),
                ),
                borderRadius: BorderRadius.circular(5),
              ),
              child: widget.isTyping
                  ? EditableText(
                      controller: _text,
                      focusNode: _focus,
                      style: style,
                      textAlign: TextAlign.center,
                      cursorColor: p.accent,
                      backgroundCursorColor: p.faint,
                      selectionColor: p.selection,
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(digits),
                      ],
                      onSubmitted: _go,
                    )
                  : Text('${widget.page + 1}', style: style),
            ),
          ),
        ),
        const SizedBox(width: 5),
        Text(
          'of ${widget.isExact ? '' : '~'}${widget.count}',
          style: TextStyle(fontSize: 12, color: p.quiet),
        ),
      ],
    );
  }
}
