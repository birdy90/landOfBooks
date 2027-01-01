part of '../paged_reader.dart';

/// Drawing pages as they are needed, and letting go of the rest.
mixin _Rendering on _PagedBase, _Geometry, _Strip {
  final _rendering = <int>{};

  /// Pages worth keeping: these, the next and the previous.
  Set<int> get _near {
    if (isScroll) {
      final now = _onStrip;
      final around = [...now, now.last + 1, now.first - 1, now.last + 2];
      return {
        for (final p in around)
          if (p >= 0 && p < sizes.length) p,
      };
    }
    final now = sheet;
    return {
      ...visible,
      ...now,
      if (now.last + 1 < sizes.length) ...sheetOf(now.last + 1),
      if (now.first > 0) ...sheetOf(now.first - 1),
    };
  }

  /// Pages of the strip that are in the view.
  List<int> get _onStrip {
    final (first, _) = _stripAt(0);
    final (last, _) = _stripAt(_view.height);
    return [for (var p = first; p <= last; p++) p];
  }

  @override
  void _show() {
    if (isScroll) return _showStrip();
    if (sheet.every(_isDone)) _put(sheet);
    final near = _near;
    for (final p in faces.keys.where((p) => !near.contains(p)).toList()) {
      faces.remove(p)!.image.dispose();
    }
    for (final p in [...sheet, ...near]) {
      _render(p);
    }
    if (zoom > 1) _sharpen();
  }

  @override
  void _showStrip() {
    visible = _onStrip;
    final near = _near;
    for (final p in faces.keys.where((p) => !near.contains(p)).toList()) {
      faces.remove(p)!.image.dispose();
    }
    for (final p in details.keys.where((p) => !visible.contains(p)).toList()) {
      details.remove(p)!.image.dispose();
    }
    final a = _from?.page, b = _to?.page;
    bool isSelected(int p) => a != null && b != null && p >= math.min(a, b) && p <= math.max(a, b);
    words.removeWhere((p, _) => !near.contains(p) && !isSelected(p));
    _links.removeWhere((p, _) => !words.containsKey(p));
    _renderStrip();
    if (zoom > 1) _sharpen();
  }

  /// One page at a time, what is on screen first. Pages that have already gone by are
  /// never drawn.
  Future<void> _renderStrip() async {
    if (_isRendering) return;
    _isRendering = true;
    try {
      while (!isGone && isScroll) {
        final next = _near
            .where((p) => faces[p]?.width != _pixels(p) && !_failed.contains(p))
            .firstOrNull;
        if (next != null) {
          await _render(next);
          if (visible.contains(next)) setReady();
          continue;
        }
        final mute = visible.where((p) => !words.containsKey(p)).firstOrNull;
        if (mute == null) return;
        words[mute] = const [];
        await _read(mute);
      }
    } finally {
      _isRendering = false;
    }
  }

  /// Text and links of a page on screen.
  Future<void> _read(int page) async {
    try {
      final (text, links) = await (_book.words(page), _book.links(page)).wait;
      if (isGone || !visible.contains(page)) return;
      words[page] = text;
      _links[page] = links;
    } catch (_) {
      // The page has no text to select.
    }
  }

  void _put(List<int> pages) {
    if (listEquals(pages, visible)) return;
    final isFirst = visible.isEmpty;
    visible = pages;
    _clearDetails();
    hit = null;
    _from = _to = null;
    final before = zoom;
    _refill();
    // A new page starts at its top, or at its end when reached from below.
    _origin = _clamp(isFirst ? Offset.zero : Offset(_origin.dx, _fromBelow ? -1e9 : _safe));
    _fromBelow = false;
    // A book that was just opened comes back to where it was.
    if (_isNew && zoom > 1) {
      final size = _sheetSize(visible);
      // Scrolled pages leave something else than a share of the page here.
      final pan = look.pan.dy > 1 ? Offset(look.pan.dx.clamp(0.0, 1.0), 0) : look.pan;
      _origin = _clamp(_view.center(Offset.zero) - pan.scale(size.width, size.height));
    }
    // A book left filling the window comes back so.
    if (_isNew && _fills(_view)) _isFilling = true;
    _isNew = false;
    if (zoom != before) onLook?.call(look);
    _keepSoon();
    words.clear();
    _links.clear();
    notifyListeners();
    setReady();
    for (final p in pages) {
      _read(p);
    }
  }

  Future<void> _render(int index) async {
    final width = _pixels(index);
    if (width < 1 ||
        faces[index]?.width == width ||
        _failed.contains(index) ||
        !_rendering.add(index))
      return;
    try {
      final image = await _book.render(index, width);
      if (isGone || !_near.contains(index)) return image.dispose();
      faces.remove(index)?.image.dispose();
      faces[index] = (width: width, image: image);
      if (!isScroll && sheet.every(_isDone)) _put(sheet);
      if (visible.contains(index)) notifyListeners();
    } catch (e) {
      debugPrint('page $index: $e');
      _failed.add(index);
      if (isGone) return;
      if (!isScroll && sheet.every(_isDone)) _put(sheet);
      notifyListeners();
      return;
    } finally {
      _rendering.remove(index);
    }
    // The window may have changed meanwhile.
    if (!isGone && _pixels(index) != width) unawaited(_render(index));
  }

  /// Saves where the zoomed page is, once it has come to rest.
  @override
  void _keepSoon() {
    _keeping?.cancel();
    _keeping = Timer(const Duration(milliseconds: 250), _keep);
  }

  void _keep() {
    _keeping?.cancel();
    if (zoom <= 1 || _view.isEmpty || visible.isEmpty) return;
    final pan = _spotIn(_view);
    if ((pan - look.pan).distanceSquared < 1e-8) return;
    look = look.copyWith(pan: pan);
    onLook?.call(look);
  }

  @override
  void relax() {
    for (final p in faces.keys.where((p) => !visible.contains(p)).toList()) {
      faces.remove(p)!.image.dispose();
    }
  }

  /// Nothing on screen waits to be drawn again.
  bool get isSharp => zoom <= 1 || _missingDetail() == null;

  bool _isSharpening = false;

  /// Renders what is on screen at the current zoom. One part at a time; the view is
  /// looked at again after each, so memory stays within a few screens.
  @override
  Future<void> _sharpen() async {
    if (_isSharpening) return;
    _isSharpening = true;
    try {
      while (!isGone) {
        if (zoom <= 1) return _clearDetails();
        final job = _missingDetail();
        if (job == null) return;
        final (page, width, area) = job;
        final image = await _book.renderPart(
          page,
          width,
          Part(
            x: area.left.round(),
            y: area.top.round(),
            width: area.width.round(),
            height: area.height.round(),
          ),
        );
        if (isGone || !visible.contains(page)) {
          image.dispose();
          continue;
        }
        details.remove(page)?.image.dispose();
        details[page] = (width: width, area: area, image: image);
        notifyListeners();
      }
    } catch (e) {
      debugPrint('zoom: $e');
    } finally {
      _isSharpening = false;
    }
  }

  (int, int, Rect)? _missingDetail() {
    final screen = Offset.zero & _view;
    for (final (page, box) in boxes) {
      final width = (box.width * ratio).round(), height = (box.height * ratio).round();
      Rect pixels(Rect r) {
        final p = r.shift(-box.topLeft);
        return Rect.fromLTRB(
          (p.left * ratio).floorToDouble().clamp(0, width.toDouble()),
          (p.top * ratio).floorToDouble().clamp(0, height.toDouble()),
          (p.right * ratio).ceilToDouble().clamp(0, width.toDouble()),
          (p.bottom * ratio).ceilToDouble().clamp(0, height.toDouble()),
        );
      }

      final need = pixels(box.intersect(screen));
      if (need.width < 1 || need.height < 1) continue;
      final have = details[page];
      if (have != null && have.width == width && have.area.expandToInclude(need) == have.area) {
        continue;
      }
      // Some room around, so that a small move needs nothing new.
      final room = screen.inflate(_view.shortestSide * .2);
      return (page, width, pixels(box.intersect(room)));
    }
    return null;
  }

  void _clearDetails() {
    for (final d in details.values) {
      d.image.dispose();
    }
    details.clear();
  }
}
