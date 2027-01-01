import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/native.dart';
import '../ui/platform.dart';
import 'reader.dart';

/// Pinch, wheel and two fingers over a book. The wheel with Command comes from AppKit,
/// see [Native.onZoom]. Zoomed pages move under the fingers; a
/// sideways swipe that begins at the edge of the page turns it.
class PageGestures extends StatefulWidget {
  const PageGestures(this.reader, {super.key, required this.child});
  final Reader reader;
  final Widget child;

  @override
  State<PageGestures> createState() => _PageGesturesState();
}

class _PageGesturesState extends State<PageGestures> with SingleTickerProviderStateMixin {
  static const _swipe = 70.0;

  double _scale = 1;
  Offset _moved = Offset.zero;
  bool _hasPanned = false;
  bool _hasPinched = false;
  bool _hasTurned = false;
  VelocityTracker _speed = VelocityTracker.withKind(PointerDeviceKind.trackpad);

  /// Keeps the page gliding after the fingers leave it.
  late final Ticker _glide = createTicker(_onGlide);
  Offset _velocity = Offset.zero;
  Duration _last = Duration.zero;

  /// When the wheel last moved a page under the view, and last turned one.
  DateTime _wheelMoved = DateTime(0), _wheelTurned = DateTime(0);
  static const _wheelRest = Duration(milliseconds: 400);
  static const _wheelStep = Duration(milliseconds: 200);

  Reader get reader => widget.reader;

  void _start(PointerPanZoomStartEvent e) {
    _glide.stop();
    reader.stop();
    _scale = 1;
    _moved = Offset.zero;
    _hasPanned = _hasPinched = _hasTurned = false;
    _speed = VelocityTracker.withKind(PointerDeviceKind.trackpad);
  }

  void _update(PointerPanZoomUpdateEvent e) {
    final delta = e.localPanDelta;
    if (e.scale != _scale) {
      _hasPinched = true;
      reader.zoomBy(e.scale / _scale, e.localPosition);
      _scale = e.scale;
    }
    if (delta == Offset.zero || _hasTurned) return;
    _speed.addPosition(e.timeStamp, e.localPan);
    if (reader.panBy(delta)) _hasPanned = true;
    _moved += delta;
    if (reader.isScroll || _hasPanned || _hasPinched) return;
    final across = _moved.dx.abs(), down = _moved.dy.abs();
    if (across > _swipe && across > down * 2) {
      _hasTurned = true;
      reader.turn(_moved.dx < 0 ? 1 : -1);
    } else if (down > _swipe && down > across * 2) {
      _hasTurned = true;
      reader.turnVertically(_moved.dy < 0 ? 1 : -1);
    }
  }

  void _end(PointerPanZoomEndEvent e) {
    if (!_hasPanned || _hasPinched) return;
    _velocity = _speed.getVelocity().clampMagnitude(0, 6000).pixelsPerSecond;
    _last = Duration.zero;
    if (_velocity.distance > 80) _glide.start();
  }

  void _onGlide(Duration now) {
    final seconds = (now - _last).inMicroseconds / 1e6;
    _last = now;
    if (_velocity.distance < 20 || !reader.panBy(_velocity * seconds) && seconds > 0) {
      return _glide.stop();
    }
    _velocity *= math.exp(-3.2 * seconds);
  }

  void _wheel(PointerSignalEvent e) {
    if (e is! PointerScrollEvent) return;
    _glide.stop();
    reader.stop();
    var delta = e.scrollDelta;
    // On macOS the wheel with Command comes from AppKit instead.
    if (!isMac && HardwareKeyboard.instance.isControlPressed) {
      if (delta.dy != 0) Native.onZoom?.call(e.position, -delta.dy);
      return;
    }
    // With Shift the wheel moves sideways. Some mice already report it that way.
    if (HardwareKeyboard.instance.isShiftPressed) {
      delta = Offset(delta.dx != 0 ? delta.dx : delta.dy, 0);
    }
    final now = DateTime.now();
    if (reader.panBy(-delta)) {
      _wheelMoved = now;
      return;
    }
    if (reader.isScroll || delta == Offset.zero) return;
    // A spin that moved a zoomed page stops at its edge.
    if (now.difference(_wheelMoved) < _wheelRest) {
      _wheelMoved = now;
      return;
    }
    // One notch can come as several events.
    if (now.difference(_wheelTurned) < _wheelStep) return;
    _wheelTurned = now;
    if (delta.dy.abs() >= delta.dx.abs()) {
      reader.turnVertically(delta.dy > 0 ? 1 : -1);
    } else {
      reader.turn(delta.dx > 0 ? 1 : -1);
    }
  }

  @override
  void didUpdateWidget(PageGestures old) {
    super.didUpdateWidget(old);
    if (old.reader != reader) _glide.stop();
  }

  @override
  void dispose() {
    _glide.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (_) {
      _glide.stop();
      reader.stop();
    },
    onPointerPanZoomStart: _start,
    onPointerPanZoomUpdate: _update,
    onPointerPanZoomEnd: _end,
    onPointerSignal: _wheel,
    child: widget.child,
  );
}
