/// Books and groups are dragged onto groups with the pointer.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../app/app_model.dart';
import '../app/groups.dart';
import '../ui/tokens.dart';
import 'progress_drop.dart';

/// Gives [builder] a controller of a scroll view that follows a drag near its top and
/// bottom edges, and knows what is carried at the moment.
class DragScroll extends StatefulWidget {
  const DragScroll({super.key, required this.builder});
  final Widget Function(BuildContext context, ScrollController scroll, Map<Shelf, GlobalKey> parts)
  builder;

  /// What is being dragged, or null. [context] is rebuilt when it changes.
  static Object? carried(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Carried>()?.data;

  @override
  State<DragScroll> createState() => _DragScrollState();
}

class _DragScrollState extends State<DragScroll> {
  final _scroll = ScrollController();
  Timer? _timer;
  Object? _data;
  final _parts = {for (final shelf in Shelf.values) shelf: GlobalKey()};

  /// Pixels in one step.
  double _speed = 0;

  static const _edge = 64.0, _fastest = 16.0;

  void _move(PointerMoveEvent e) {
    if (_data == null) return;
    final height = context.size?.height ?? 0;
    final y = e.localPosition.dy;
    final depth = y < _edge
        ? y - _edge
        : y > height - _edge
        ? y - height + _edge
        : 0.0;
    _speed = (depth / _edge).clamp(-1.0, 1.0) * _fastest;
    if (_speed == 0) return _stop();
    _timer ??= Timer.periodic(const Duration(milliseconds: 16), (_) {
      if (!_scroll.hasClients) return;
      final at = _scroll.position;
      _scroll.jumpTo(math.max(0, math.min(at.maxScrollExtent, at.pixels + _speed)));
    });
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
  }

  void _end(PointerEvent e) {
    _stop();
    if (_data != null) setState(() => _data = null);
  }

  void _carry(Object data) => setState(() => _data = data);

  @override
  void dispose() {
    _stop();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerMove: _move,
    onPointerUp: _end,
    onPointerCancel: _end,
    child: _Carried(
      _data,
      child: Builder(builder: (context) => widget.builder(context, _scroll, _parts)),
    ),
  );
}

class _Carried extends InheritedWidget {
  const _Carried(this.data, {required super.child});
  final Object? data;

  @override
  bool updateShouldNotify(_Carried old) => old.data != data;
}

/// [child] can be taken to a group. [data] is an [Entry] or the path of a group.
class Carried extends StatelessWidget {
  const Carried(this.app, this.data, {super.key, required this.picture, required this.child});
  final AppModel app;
  final Object data;

  /// What follows the pointer.
  final Widget picture;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scroll = context.findAncestorStateOfType<_DragScrollState>();
    return _Drag(
      data: data,
      maxSimultaneousDrags: app.isMovingFiles ? 0 : 1,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      onDragStarted: () => scroll?._carry(data),
      feedback: Transform.translate(
        offset: const Offset(-30, -40),
        child: Opacity(
          opacity: .85,
          child: SizedBox(width: Sizes.coverWidth * .55, child: FittedBox(child: picture)),
        ),
      ),
      childWhenDragging: Opacity(opacity: .4, child: child),
      child: child,
    );
  }
}

/// A drag of the main button that leaves a click its small shakes, and leaves fingers to
/// scroll the list.
class _Drag extends Draggable<Object> {
  const _Drag({
    required super.data,
    required super.feedback,
    required super.child,
    super.childWhenDragging,
    super.maxSimultaneousDrags,
    super.dragAnchorStrategy,
    super.onDragStarted,
  });

  @override
  MultiDragGestureRecognizer createRecognizer(GestureMultiDragStartCallback onStart) =>
      _Recognizer()..onStart = onStart;
}

class _Recognizer extends MultiDragGestureRecognizer {
  _Recognizer()
    : super(
        debugOwner: null,
        supportedDevices: const {PointerDeviceKind.mouse, PointerDeviceKind.stylus},
        allowedButtonsFilter: (buttons) => buttons == kPrimaryButton,
      );

  @override
  MultiDragPointerState createNewPointerState(PointerDownEvent event) =>
      _Pointer(event.position, event.kind, gestureSettings);

  @override
  String get debugDescription => 'drag of a book';
}

class _Pointer extends MultiDragPointerState {
  _Pointer(super.initialPosition, super.kind, super.gestureSettings);

  @override
  void checkForResolutionAfterMove() {
    if (pendingDelta!.distance > 8) resolve(GestureDisposition.accepted);
  }

  @override
  void accepted(GestureMultiDragStartCallback starter) => starter(initialPosition);
}

/// Takes what is dragged into the group [into]. [builder] is told when something that
/// would go there is over it.
class DropIntoGroup extends StatelessWidget {
  const DropIntoGroup(this.app, this.into, {super.key, required this.builder});
  final AppModel app;
  final String into;
  final Widget Function(bool isOver) builder;

  bool _takes(Object data) => switch (data) {
    final Entry entry => _with(entry).any((e) => e.folder != into),
    final String group => parentOfGroup(group) != into && !isInGroup(into, group),
    _ => false,
  };

  /// A picked book takes the other picked ones along.
  List<Entry> _with(Entry entry) => app.isPicked(entry) ? app.picked : [entry];

  void _move(List<Entry> books) {
    final moved = [
      for (final e in books)
        if (e.folder != into) e,
    ];
    if (books.length > 1 || app.isPicking) app.stopPicking();
    unawaited(app.moveToGroup(moved, into));
  }

  @override
  Widget build(BuildContext context) => DragTarget<Object>(
    onWillAcceptWithDetails: (d) => _takes(d.data),
    onAcceptWithDetails: (d) => switch (d.data) {
      final Entry entry => _move(_with(entry)),
      final String group => unawaited(app.moveGroup(group, into)),
      _ => null,
    },
    builder: (context, waiting, _) => builder(waiting.isNotEmpty),
  );
}
