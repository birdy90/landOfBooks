import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show HardwareKeyboard, KeyEvent;
import 'package:flutter/widgets.dart';

import '../app/app_model.dart';
import '../core/native.dart';
import '../core/rust/book.dart' as rust;
import '../reader/flow_layout.dart';
import '../reader/flow_reader.dart';
import '../reader/page_bar.dart';
import '../reader/paged_reader.dart';
import '../reader/reader.dart';
import '../reader/typefaces.dart';
import '../ui/tokens.dart';

/// Goes through the app by itself with real AppKit events and writes a report and
/// pictures next to the library. Run it on a separate library.
class AutoRun {
  AutoRun(this.app, this.parts);
  final AppModel app;

  /// Names of parts, and a number for the place of the window on the screen.
  final Set<String> parts;

  /// How long the library and the last book took at launch.
  static String launch = '';

  /// macOS gives no frames to a window nobody can see, as with a locked screen.
  static Future<bool> isHidden() async {
    if (await Native.dev<bool>('isLocked') ?? false) return true;
    final shown = WidgetsBinding.instance.waitUntilFirstFrameRasterized.then((_) => false);
    return shown.timeout(const Duration(seconds: 2), onTimeout: () => true);
  }

  /// Draws the frames by itself and takes pictures from its own canvas.
  Future<void> runHidden() async {
    _isHidden = true;
    unawaited(Native.firstFrame());
    unawaited(_drawForever());
    await app.start();
    await run();
    exit(0);
  }

  bool _isHidden = false;

  /// Draws nothing while the use of the processor is measured.
  bool _isResting = false;

  Future<void> _drawForever() async {
    while (true) {
      if (_isResting) {
        await _wait(200);
        continue;
      }
      final frame = WidgetsBinding.instance.endOfFrame;
      WidgetsBinding.instance.scheduleWarmUpFrame();
      await frame;
      await _wait(8);
    }
  }

  Future<bool> _capture(String path) async {
    if (!_isHidden) return await Native.dev<bool>('shot', {'path': path}) ?? false;
    final view = WidgetsBinding.instance.renderViews.first;
    // ignore: invalid_use_of_protected_member
    final layer = view.layer! as OffsetLayer;
    final image = await layer.toImage(Offset.zero & view.size * view.flutterView.devicePixelRatio);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    await File(path).writeAsBytes(png!.buffer.asUint8List());
    return true;
  }

  final _log = StringBuffer();
  int _failures = 0;

  void log(String s) {
    _log.writeln(s);
    File('${app.folder}/progress.txt').writeAsStringSync('$_log');
  }

  void check(String what, bool ok, [Object? detail]) {
    if (!ok) _failures++;
    log('${ok ? 'ok  ' : 'FAIL'} $what${detail == null ? '' : '  [$detail]'}');
  }

  Future<void> run() async {
    final all = <String, Future<void> Function()>{
      'populate': _populate,
      'list': _list,
      'close': () async => [...app.tabs].forEach(app.close),
      'place': _place,
      'pages': _pages,
      'tabs': _tabs,
      'lookup': _lookUp,
      'paged': _paged,
      'drop': _drop,
      'shots': _shots,
      'empty': () => _shot('empty'),
      'missing': _missing,
      'locate': _locate,
      'full': _full,
      'keys': _keys,
      'region': _region,
      'panel': _panel,
      'zoom': _zoom,
      'paper': _paper,
      'locked': _locked,
      'flow': _flow,
      'counted': _counted,
      'styles': _styles,
      'links': _links,
      'notes': _notes,
      'gotonote': _goToNote,
      'scrolltext': _scrollText,
      'scrollpages': _scrollPages,
      'papers': _papers,
      'look': _look,
      'fixed': _fixed,
      'unlock': _unlock,
      'broken': _broken,
      'memory': _memory,
      'quiet': _quiet,
      'launch': () async => log('     $launch'),
      'rest': _rest,
      'hold': () => _wait(25000),
      'fixedlinks': _fixedLinks,
      'manypages': _manyPages,
      'original': _original,
      'edges': _edges,
      'spread': _spread,
      'theme': _theme,
      'last': _last,
      'leave': _leave,
    };
    log(_isHidden ? 'the window is hidden: frames are drawn by the run itself' : 'normal window');
    final slot = parts.map(int.tryParse).nonNulls.firstOrNull ?? 0;
    await Native.dev<void>('slot', {'index': slot});
    await _wait(300);
    for (final name in parts.where(all.containsKey)) {
      log('== $name');
      try {
        await all[name]!();
      } catch (e, s) {
        check('no exception', false, '$e\n$s');
      }
    }
    await app.saved();
    log('$_failures failed');
    await File('${app.folder}/report.txt').writeAsString('$_log');
  }

  // Helpers

  Future<void> _wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

  Future<bool> _until(bool Function() ready, {int seconds = 10}) async {
    final clock = Stopwatch()..start();
    while (!ready()) {
      if (clock.elapsed.inSeconds >= seconds) return false;
      await _wait(5);
    }
    return true;
  }

  Future<void> _settle() async {
    await _wait(30);
    WidgetsBinding.instance.scheduleFrame();
    await WidgetsBinding.instance.endOfFrame;
    await _wait(60);
  }

  Future<void> _mouse(String type, double x, double y, {int clicks = 1}) async {
    await Native.dev<void>('mouse', {'type': type, 'x': x, 'y': y, 'clicks': clicks});
    await _wait(25);
  }

  Future<void> _click(double x, double y, {int clicks = 1}) async {
    await _mouse('down', x, y, clicks: clicks);
    await _mouse('up', x, y, clicks: clicks);
  }

  Future<void> _key(String text, int code, [List<String> flags = const []]) async {
    await Native.dev<void>('key', {'text': text, 'code': code, 'flags': flags});
    await _wait(120);
  }

  Future<void> _shot(String name) async {
    // The theme follows the system. For the other one start the app with
    // -AppleInterfaceStyle Dark.
    final isDark = WidgetsBinding.instance.platformDispatcher.platformBrightness == Brightness.dark;
    final file = '$name-${isDark ? 'dark' : 'light'}.png';
    await _settle();
    check('picture $file', await _capture('${app.folder}/$file'));
  }

  Entry _book(String part) => app.entries.firstWhere((e) => e.path.contains(part));

  Future<T> _open<T>(String part) async {
    await app.openBook(_book(part));
    await _until(() => app.active?.reader is T);
    await _settle();
    await _until(
      () => switch (app.active!.reader) {
        final FlowReader r => r.layout != null,
        final PagedReader r => r.visible.isNotEmpty,
        _ => false,
      },
    );
    return app.active!.reader! as T;
  }

  // Parts

  /// Files come from outside, as "Open with" does.
  Future<void> _populate() async {
    await _until(() => app.tabs.isNotEmpty);
    var seen = -1;
    while (seen != app.tabs.length) {
      seen = app.tabs.length;
      await _wait(700);
    }
    await _until(() => app.entries.every((e) => e.cover != Cover.notMade), seconds: 20);
    await _list();
  }

  Future<void> _list() async {
    for (final e in app.entries) {
      log(
        '  ${e.id} ${e.book.format} cover=${e.cover.name} missing=${e.isMissing} '
        '${e.place} ${(e.progress * 100).toStringAsFixed(1)}% '
        '"${e.book.title}" / ${e.book.author} / ${e.path.split('/').last}',
      );
    }
    log('  tabs: ${[for (final t in app.tabs) t.entry.id]}, active ${app.active?.entry.id}');
    final opened = [
      for (final t in app.tabs)
        if (t.reader != null) t.entry.id,
    ];
    log('  opened readers: $opened');
  }

  /// Options and window size must not move the reader.
  Future<void> _place() async {
    for (final (part, turns) in [('Шолохов', 9), ('Alice', 14)]) {
      final r = await _open<FlowReader>(part);
      for (var i = 0; i < turns; i++) {
        r.turn(1);
        await _until(() => true);
        await _wait(40);
      }
      if (r.page == 0) {
        r.turn(1);
        await _wait(40);
      }
      final start = r.place, page = r.page;
      String first() => r.layout!.pages[r.page].text.replaceAll('\u00AD', '');
      final text = first();
      bool holds() {
        final pages = r.layout!.pages;
        return r.place == start &&
            pages[r.page].start <= start.offset &&
            (r.page + 1 == pages.length || pages[r.page + 1].start > start.offset);
      }

      var bad = 0;
      for (var i = 0; i < 20; i++) {
        app.run(i.isEven ? 'hyphens' : 'bookStyles');
        await _wait(60);
        if (!holds()) bad++;
      }
      check('$part: 20 option changes keep the place', bad == 0, '$start page $page');
      for (final (w, h) in [(700, 600), (1300, 900), (560, 420), (1080, 800)]) {
        await Native.dev<void>('resize', {'width': w.toDouble(), 'height': h.toDouble()});
        await _wait(150);
        await _settle();
        if (!holds()) bad++;
      }
      check('$part: 4 window sizes keep the place', bad == 0);
      check('$part: same page and text at the end', r.page == page && first() == text);
      for (final step in [1, 1, 1, -1, -1, -1, -1, -1, 0]) {
        r.zoomStep(step);
        await _settle();
        if (!holds()) bad++;
      }
      check('$part: 9 text size changes keep the place', bad == 0 && r.page == page);
    }
  }

  /// Every page of every flowing book: no text lost, repeated or cut.
  Future<void> _pages() async {
    for (final part in ['Шолохов', 'Alice', 'famous']) {
      final r = await _open<FlowReader>(part);
      await r.goTo((chapter: 0, offset: 0));
      var wrong = 0, over = 0, pages = 0, chapters = 0, longest = 0, unordered = 0;
      final lines = <int>[];
      while (true) {
        chapters++;
        final layout = r.layout!;
        pages += layout.pages.length;
        final want = [
          for (final b in layout.blocks)
            if (b.block.kind == rust.BlockKind.text)
              for (final run in b.block.runs) run.text,
        ].join();
        if (want != layout.pages.map((p) => p.text).join()) wrong++;
        for (final (i, p) in layout.pages.indexed) {
          if (i > 0 && p.start <= layout.pages[i - 1].start) unordered++;
          final s = p.slices.lastOrNull;
          if (s != null && s.top + s.height > layout.style.size.height + 1) over++;
        }
        for (final b in layout.blocks) {
          if (b.lines.length < 4 || b.block.runs.any((r) => r.size != 1)) continue;
          final n = b.painter!.plainText.replaceAll(softHyphen, '').length ~/ (b.lines.length - .5);
          lines.add(n);
          if (n > longest) longest = n;
        }
        final was = r.chapter;
        r.page = layout.pages.length - 1;
        r.turn(1);
        if (!await _until(() => r.chapter != was, seconds: 1)) break;
      }
      lines.sort();
      check(
        '$part: $chapters chapters, $pages pages',
        wrong == 0 && over == 0 && unordered == 0,
        'wrong text $wrong, overfull $over, bad order $unordered',
      );
      log(
        '     column ${r.layout!.style.size.width}, characters per line: '
        'median ${lines[lines.length ~/ 2]}, most $longest; end at ${r.status}',
      );
    }
  }

  Future<void> _tabs() async {
    for (final t in [...app.tabs]) {
      app.close(t);
    }
    for (final part in ['Alice', 'Bonsai', 'Шолохов']) {
      await _open<Object>(part);
    }
    final [a, b, c] = app.tabs;
    final y = app.titleBar.height / 2, left = app.titleBar.lights + 14;
    double x(int i) => left + 36 + Sizes.tabMaxWidth * (i + .4);
    log('     title bar ${app.titleBar}');

    await _click(x(0), y);
    check('click on a tab', app.active == a);
    await _click(left + 16, y);
    check('click on home', app.active == null);
    await _key('\t', 48, ['control']);
    check('Ctrl+Tab', app.active == a);
    await _key('\u0019', 48, ['control', 'shift']);
    check('Ctrl+Shift+Tab', app.active == null);
    await _key('3', 20, ['command']);
    check('Cmd+3', app.active == b);
    await _key('9', 25, ['command']);
    check('Cmd+9 is the last tab', app.active == c);
    await _key('1', 18, ['command']);
    check('Cmd+1 is home', app.active == null);

    await _mouse('down', x(0), y);
    for (var i = 1; i <= 12; i++) {
      await _mouse('drag', x(0) + i * 38, y);
    }
    await _shot('dragging');
    await _mouse('up', x(0) + 12 * 38, y);
    await _wait(250);
    check('drag reorders', app.tabs.indexOf(a) == 2, [for (final t in app.tabs) t.entry.id]);

    final before = (await Native.dev<List<Object?>>('frame'))!;
    await _click(900, y, clicks: 1);
    await _click(900, y, clicks: 2);
    await _wait(700);
    final zoomed = (await Native.dev<List<Object?>>('frame'))!;
    check('double click on empty title bar zooms', '$zoomed' != '$before', '$before $zoomed');
    await Native.dev<void>('resize', {'width': 1080.0, 'height': 800.0});
    await _settle();

    await _click(x(1), y);
    final closed = app.active!;
    await _click(left + 36 + Sizes.tabMaxWidth * 2 - 16, y);
    await _wait(100);
    check('close button', !app.tabs.contains(closed) && app.tabs.length == 2);
    await _key('w', 13, ['command']);
    check('Cmd+W', app.tabs.length == 1);

    // Each tab has its own place.
    final pdf = await _open<PagedReader>('Bonsai');
    final start = pdf.page;
    await _key('\uF703', 124);
    await _key('\uF703', 124);
    check('arrow keys turn pages', pdf.page == start + 2, pdf.status);
    await _click(1050, 400);
    await _wait(60);
    check('click at the right edge', pdf.page == start + 3, pdf.status);
    await _click(30, 400);
    await _wait(60);
    check('click at the left edge', pdf.page == start + 2, pdf.status);
    final entry = _book('Bonsai');
    app.close(app.active!);
    await _wait(100);
    final again = await _open<PagedReader>('Bonsai');
    check('closed book opens at its page', again.page == start + 2);
    await app.openBook(entry);
    check('open book gets no second tab', app.tabs.where((t) => t.entry == entry).length == 1);
  }

  Future<void> _lookUp() async {
    final shown = Native.shownDefinitions;
    for (final part in ['Шолохов', 'DER_DIE', 'sample1']) {
      final Offset at;
      if (part == 'Шолохов') {
        final r = await _open<FlowReader>(part);
        await r.goTo((chapter: 5, offset: 0));
        await _settle();
        at = _longWord(r);
      } else {
        final r = await _open<PagedReader>(part);
        if (part == 'DER_DIE' && r.page < 20) {
          r.turn(20);
          await _settle();
        }
        at = await _pagedWord(r);
      }
      final reader = app.active!.reader!;
      final place = reader.place;
      shown.clear();
      await _click(at.dx, at.dy);
      await _wait(400);
      check('$part: one click does nothing', shown.isEmpty);
      await _click(at.dx, at.dy);
      await _click(at.dx - 90, at.dy + 60);
      await _wait(400);
      check('$part: two quick clicks in different places do nothing', shown.isEmpty);

      await _click(at.dx, at.dy);
      await _click(at.dx, at.dy, clicks: 2);
      await _wait(900);
      check('$part: double click', shown.length == 1, shown);
      await _shot('lookup-${part == 'Шолохов' ? 'epub' : part}');
      await _key('\u001b', 53);
      await _wait(400);

      for (final route in ['quickLook', 'pressure']) {
        shown.clear();
        await _mouse('down', at.dx, at.dy);
        await Native.dev<void>('forceClick', {'route': route, 'x': at.dx, 'y': at.dy});
        await Native.dev<void>('forceClick', {'route': 'pressure', 'x': at.dx, 'y': at.dy});
        await _mouse('up', at.dx, at.dy);
        await _wait(300);
        check('$part: force click by $route, once', shown.length == 1, shown);
        await _key('\u001b', 53);
        await _wait(300);
      }
      shown.clear();
      await _mouse('rightDown', at.dx, at.dy);
      await _mouse('rightUp', at.dx, at.dy);
      await _wait(400);
      await _key('\uF701', 125);
      await _key('\r', 36);
      await _wait(500);
      check('$part: right click, Look Up', shown.length == 1, shown);
      await _key('\u001b', 53);
      await _wait(300);

      shown.clear();
      await _mouse('down', 1050, 400);
      await Native.dev<void>('forceClick', {'route': 'pressure', 'x': 1050.0, 'y': 400.0});
      await _mouse('up', 1050, 400);
      await _wait(200);
      check('$part: force click at the edge turns no page', reader.place == place && shown.isEmpty);
      await _click(1050, 400);
      await _wait(200);
      check('$part: the next click there does', reader.place != place);
      reader.turn(-1);
      await _wait(200);
    }
  }

  /// The middle of a long word that is on screen.
  Future<Offset> _pagedWord(PagedReader r) async {
    await _until(() => r.words[r.page]?.isNotEmpty ?? false);
    await _wait(200);
    final view = r.pageKey.currentContext!.findRenderObject()! as RenderBox;
    final box = r.boxes.first.$2;
    for (final w in r.words[r.page]!.where((w) => w.text.length > 7)) {
      final at = Offset(
        box.left + (w.left + w.right) / 2 * box.width,
        box.top + (w.top + w.bottom) / 2 * box.height,
      );
      if (view.size.contains(at) && at.dx > 90 && at.dx < view.size.width - 90) {
        return view.localToGlobal(at);
      }
    }
    throw StateError('no word');
  }

  Offset _longWord(FlowReader r) {
    final box = r.pageKey.currentContext!.findRenderObject()! as RenderBox;
    for (var y = 150.0; y < box.size.height; y += 10) {
      for (var x = 150.0; x < box.size.width - 60; x += 30) {
        final hit = r.layout!.pages[r.page].wordAt(Offset(x, y), r.layout!);
        if (hit != null && hit.text.contains(softHyphen) && hit.boxes.length == 1) {
          return box.localToGlobal(r.origins.first + hit.boxes.first.center);
        }
      }
    }
    throw StateError('no long word');
  }

  /// Time from asking for a page to the frame with it.
  Future<void> _paged() async {
    final rasters = <int>[];
    WidgetsBinding.instance.addTimingsCallback((all) {
      for (final t in all) {
        rasters.add(t.timestampInMicroseconds(ui.FramePhase.rasterFinishWallTime));
      }
    });
    await Native.dev<bool>('retina');
    await _wait(500);
    for (final part in ['Bonsai', 'Lamzin', 'sample2']) {
      final r = await _open<PagedReader>(part);
      r.turn(-r.page);
      await _wait(500);
      final starts = <int>[], ends = <int>[];
      for (var i = 0; i < 12; i++) {
        var shownAt = 0;
        void note() {
          if (shownAt == 0 && r.visible.contains(r.page)) {
            shownAt = DateTime.now().microsecondsSinceEpoch;
          }
        }

        r.addListener(note);
        starts.add(DateTime.now().microsecondsSinceEpoch);
        r.turn(i.isEven ? 7 : 1); // A page that is not ready, then one that is.
        await _until(() => shownAt != 0);
        r.removeListener(note);
        ends.add(shownAt);
        await _wait(350);
      }
      await _wait(1200);
      List<double> times(int from) => [
        for (var i = from; i < 12; i += 2)
          (rasters.firstWhere((t) => t >= ends[i], orElse: () => 0) - starts[i]) / 1000,
      ]..sort();
      final cold = times(0), warm = times(1);
      log(
        '     $part, ${r.faces[r.page]!.width} px: new page median ${cold[3]} max ${cold.last} ms; '
        'next page median ${warm[3]} max ${warm.last} ms',
      );
    }
  }

  Future<void> _drop() async {
    final paths = [for (final e in app.entries.take(2)) e.path];
    await Native.dev<void>('drop', {'paths': paths, 'hoverOnly': true});
    await _wait(100);
    check('drop highlight', app.isDropping);
    await _shot('drop');
    // The sandbox lets a real drop read the file; this one relies on earlier access.
    await Native.dev<void>('drop', {'paths': paths});
    await _wait(800);
    check('drop ends', !app.isDropping, 'notice: ${app.notice}, tabs ${app.tabs.length}');
  }

  Future<void> _shots() async {
    app.select(null);
    await _wait(300);
    await _shot('gallery');
    final epub = await _open<FlowReader>('Шолохов');
    await epub.goTo((chapter: 5, offset: 0));
    await _shot('epub');
    final alice = await _open<FlowReader>('Alice');
    while (!alice.layout!.pages[alice.page].slices.any((s) => s.pictures.isNotEmpty) ||
        alice.chapter < 2) {
      alice.turn(1);
      await _wait(40);
    }
    await _wait(300);
    await _shot('alice');
    await _open<PagedReader>('DER_DIE');
    await _wait(300);
    await _shot('pdf');
    await Native.dev<bool>('retina');
    await _wait(600);
    await _open<FlowReader>('Alice');
    await _wait(400);
    await _shot('alice-retina');
  }

  /// What the window server was told: where the title bar moves the window.
  Future<void> _region() async {
    app.select(app.tabs.first);
    await _wait(400);
    log('     controls end at ${app.titleBar.lights + 14 + 72 + Sizes.tabMaxWidth}');
    log('${await Native.dev<String>('dragRegion')}');
    await Native.dev<String>('dragRegion', {'unshielded': true});
    await _wait(500);
    log('Without the shield:\n${await Native.dev<String>('dragRegion')}');
    app.moveTab(app.tabs.first, 1);
    await _settle();
  }

  Future<void> _panel() async {
    app.run('open');
    app.run('open');
    await _wait(700);
    final first = await Native.dev<String>('sheet');
    app.run('open');
    await _click(300, 300);
    await _wait(300);
    check('one panel, attached to the window', first != null, first);
    await Native.dev<String>('sheet', {'close': true});
    await _wait(700);
    check('nothing behind it', await Native.dev<String>('sheet') == null);
    app.run('open');
    await _wait(700);
    check('opens again', await Native.dev<String>('sheet') != null);
    await Native.dev<String>('sheet', {'close': true});
    await _wait(500);
  }

  Future<void> _scroll(double dx, double dy, {String? phase, bool command = false}) async {
    await Native.dev<void>('scroll', {
      'x': 540.0,
      'y': 300.0,
      'dx': dx,
      'dy': dy,
      'phase': ?phase,
      'command': command,
    });
    await _wait(16);
  }

  /// A pinch the way the engine reports it. AppKit has no public way to make one.
  Future<void> _pinch(double scale) async {
    const at = Offset(500, 340);
    final view = ui.PlatformDispatcher.instance.implicitView!;
    void send(ui.PointerChange change, double scale) {
      ui.PlatformDispatcher.instance.onPointerDataPacket!(
        ui.PointerDataPacket(
          data: [
            ui.PointerData(
              viewId: view.viewId,
              device: 77,
              kind: ui.PointerDeviceKind.trackpad,
              change: change,
              timeStamp: Duration(microseconds: DateTime.now().microsecondsSinceEpoch),
              physicalX: at.dx * view.devicePixelRatio,
              physicalY: at.dy * view.devicePixelRatio,
              pointerIdentifier: 7001,
              scale: scale,
            ),
          ],
        ),
      );
    }

    send(ui.PointerChange.add, 0);
    send(ui.PointerChange.panZoomStart, 1);
    for (var i = 1; i <= 10; i++) {
      send(ui.PointerChange.panZoomUpdate, 1 + (scale - 1) * i / 10);
      await _wait(16);
    }
    send(ui.PointerChange.panZoomEnd, 1);
    send(ui.PointerChange.remove, 0);
    await _wait(50);
  }

  Future<void> _zoom() async {
    for (final part in ['DER_DIE', 'sample1', 'Lamzin']) {
      final r = await _open<PagedReader>(part);
      r.turn((part == 'DER_DIE' ? 20 : 3) - r.page);
      await _wait(500);
      r.zoomStep(0);
      await _wait(200);
      final page = r.page;
      const at = Offset(500, 200);
      Offset under() {
        final box = r.boxes.first.$2;
        return Offset((at.dx - box.left) / box.width, (at.dy - box.top) / box.height);
      }

      // The page point under the pointer stays there, once there is room to move.
      r.zoomBy(3, const Offset(540, 380));
      final before = under();
      for (var i = 0; i < 10; i++) {
        r.zoomBy(1.05, at);
        await _wait(16);
      }
      final off = (under() - before).distance * r.boxes.first.$2.height;
      check('$part: zoom keeps the point under the pointer', off < 1.5, '$off px');
      final clock = Stopwatch()..start();
      final width = (r.boxes.first.$2.width * r.ratio).round();
      await _until(() => r.details[page]?.width == width);
      final d = r.details[page]!;
      log(
        '     ${(r.zoom * 100).round()}%: sharp after ${clock.elapsedMilliseconds} ms with the '
        '120 ms wait, part ${d.image.width}x${d.image.height} of a page $width px wide',
      );
      await _shot('zoom-$part');

      for (var i = 0; i < 8; i++) {
        r.zoomBy(1.3, at);
        await _wait(16);
      }
      await _wait(900);
      final big = r.details[page]!.image;
      check(
        '$part: 800% uses little memory',
        r.zoom == 8 && big.width * big.height < 2.5e6,
        '${big.width}x${big.height}',
      );
      await _key('0', 29, ['command']);
      check('$part: Cmd+0', r.zoom == 1 && r.page == page);
      await _key('+', 24, ['command', 'shift']);
      await _key('=', 24, ['command']);
      check('$part: Cmd+plus twice', r.zoom == 1.5, r.zoom);
      await _key('-', 27, ['command']);
      check('$part: Cmd+minus', r.zoom == 1.25, r.zoom);

      await _scroll(0, -60, command: true);
      check('$part: Cmd+wheel', r.zoom > 1.25, r.zoom);
      final top = r.boxes.first.$2.top;
      await _scroll(0, -40);
      check('$part: wheel moves the page', r.boxes.first.$2.top < top && r.page == page);
      final was = r.boxes.first.$2.topLeft;
      await _scroll(0, 0, phase: 'began');
      for (var i = 0; i < 6; i++) {
        await _scroll(-4, -8, phase: 'changed');
      }
      await _scroll(0, 0, phase: 'ended');
      await _wait(700);
      check('$part: two fingers move it', r.boxes.first.$2.topLeft != was && r.page == page);
      await _mouse('down', 540, 400);
      final held = r.boxes.first.$2.topLeft;
      for (var i = 1; i < 8; i++) {
        await _mouse('drag', 540 + i * 6, 400 + i * 10);
      }
      await _mouse('up', 588, 480);
      check('$part: mouse drag moves it', r.boxes.first.$2.topLeft != held && r.page == page);

      final before2 = r.zoom;
      await _pinch(1.6);
      check('$part: pinch', (r.zoom / before2 - 1.6).abs() < .02, r.zoom);
      r.zoomStep(0);
      await _wait(200);
      Future<void> swipe(double dx) async {
        await _scroll(0, 0, phase: 'began');
        for (var i = 0; i < 10; i++) {
          await _scroll(dx, 0, phase: 'changed');
        }
        await _scroll(0, 0, phase: 'ended');
        await _wait(300);
      }

      await swipe(-20);
      check('$part: a swipe turns one page', r.page == page + 1, r.page);
      await swipe(20);
      check('$part: and back', r.page == page);
      await _scroll(0, -80);
      check('$part: the wheel does not turn pages', r.page == page);

      r.zoomBy(2.3, const Offset(400, 200));
      await _wait(700);
      if (part == 'Lamzin') continue; // It has no text layer.
      final word = await _pagedWord(r);
      Native.shownDefinitions.clear();
      await _click(word.dx, word.dy);
      await _click(word.dx, word.dy, clicks: 2);
      await _wait(500);
      check(
        '$part: Look Up while zoomed',
        Native.shownDefinitions.length == 1,
        Native.shownDefinitions,
      );
      await _shot('zoom-word-$part');
      await _key('\u001b', 53);
      await _wait(300);
    }
    final r = await _open<FlowReader>('Alice');
    await r.goTo((chapter: 4, offset: 900));
    final start = r.place;
    await _key('0', 29, ['command']);
    await _key('+', 24, ['command', 'shift']);
    check('text: Cmd+plus', r.fontSize == 20, r.fontSize);
    for (var i = 0; i < 6; i++) {
      await _scroll(0, -20, command: true);
    }
    check('text: Cmd+wheel', r.fontSize > 20 && r.place == start, r.fontSize);
    final small = r.fontSize;
    await _pinch(.7);
    check('text: pinch', r.fontSize < small && r.place == start, r.fontSize);
    await _shot('zoom-text');
  }

  /// Everything new for PDF and DjVu: two pages, contents, the bar, selection.
  Future<void> _paper() async {
    final r = await _open<PagedReader>('DER_DIE');
    await Native.dev<void>('resize', {'width': 800.0, 'height': 800.0});
    await _settle();
    check('narrow window: one page', r.sheet.length == 1);
    await Native.dev<void>('resize', {'width': 1240.0, 'height': 800.0});
    await _settle();
    r.goTo(10);
    await _until(() => r.visible.length == 2);
    check('wide window: two pages, the first alone', '${r.sheet}' == '[9, 10]', r.status);
    app.run('coverAlone');
    await _until(() => r.visible.first == 10);
    check('shifted by one', '${r.visible}' == '[10, 11]', r.status);
    app.run('coverAlone');
    app.run('pagesOne');
    await _settle();
    check('one page by choice', r.sheet.length == 1);
    app.run('pagesTwo');
    await _until(() => r.visible.length == 2);
    r.turn(1);
    await _settle();
    await _until(() => r.visible.first == 11);
    check('a turn moves by two', '${r.visible}' == '[11, 12]');
    r.goTo(0);
    await _settle();
    check('the first page alone', '${r.sheet}' == '[0]');
    r.goTo(r.sizes.length - 1);
    await _settle();
    check('the end', r.progress == 1, r.sheet);

    r.goTo(21);
    app.run('contents');
    final items = await r.outline;
    log(
      '     ${items.length} chapters, deepest ${items.fold(0, (a, i) => i.depth > a ? i.depth : a)}',
    );
    await _until(() => r.visible.contains(21));
    await _wait(400);

    // The bar.
    final view = r.pageKey.currentContext!.findRenderObject()! as RenderBox;
    final middle = view.localToGlobal(view.size.center(Offset.zero));
    await _mouse('move', middle.dx, 400);
    await _mouse('move', middle.dx, 745);
    await _wait(400);
    await _shot('paper-bar');
    Rect on(Type type) {
      late Rect found;
      void look(Element e) {
        if (e.widget.runtimeType == type) {
          final b = e.renderObject! as RenderBox;
          found = b.localToGlobal(Offset.zero) & b.size;
        }
        e.visitChildren(look);
      }

      WidgetsBinding.instance.rootElement!.visitChildren(look);
      return found;
    }

    final slider = on(PageSlider);
    await _mouse('down', slider.left + 20, slider.center.dy);
    await _mouse('drag', slider.center.dx - 10, slider.center.dy);
    await _mouse('drag', slider.center.dx, slider.center.dy);
    await _mouse('up', slider.center.dx, slider.center.dy);
    await _settle();
    check('the slider goes to the middle', (r.page - 52).abs() <= 2, r.status);
    final field = on(PageField);
    await _click(field.left + 10, field.center.dy);
    await _wait(200);
    await _key('3', 20);
    await _key('3', 20);
    await _shot('paper-typing');
    await _key('\r', 36);
    await _settle();
    check('a typed page', r.sheet.contains(32), r.status);
    final typed = r.page;
    await _key(' ', 49);
    await _settle();
    check('keys turn pages again', r.page != typed, r.status);
    await _mouse('move', middle.dx, 300);
    await _wait(900);

    // Selection.
    await _until(() => r.words[r.visible.first]?.isNotEmpty ?? false);
    final (first, box) = r.boxes.first;
    final all = r.words[first]!;
    final a = all[all.length ~/ 4], b = all[all.length ~/ 2];
    Offset at(double x, double y) =>
        view.localToGlobal(Offset(box.left + x * box.width, box.top + y * box.height));
    final from = at(a.left + .0005, (a.top + a.bottom) / 2);
    final to = at(b.right, (b.top + b.bottom) / 2);
    await _mouse('down', from.dx, from.dy);
    for (var i = 1; i <= 8; i++) {
      final p = Offset.lerp(from, to, i / 8)!;
      await _mouse('drag', p.dx, p.dy);
    }
    await _mouse('up', to.dx, to.dy);
    final text = r.selectedText;
    check(
      'selection runs from the first word to the last',
      text.startsWith(a.text) && text.endsWith(b.text),
      '${text.length} letters: ${text.replaceAll('\n', ' / ')}',
    );
    await _shot('paper-selection');
    Native.copied = [];
    await _key('c', 8, ['command']);
    check('Cmd+C copies it', Native.copied!.length == 1 && Native.copied!.first == text);
    await _click(to.dx, to.dy + 60);
    await _wait(500);
    check('a click takes it away', r.selection.isEmpty);

    final djvu = await _open<PagedReader>('sample1');
    app.run('pagesAuto');
    await _wait(500);
    await _shot('paper-djvu');
    log('     sample1: ${(await djvu.outline).length} chapters');
    app.run('contents');
  }

  Future<void> _spread() async {
    final r = await _open<PagedReader>('DER_DIE');
    await Native.dev<void>('resize', {'width': 1240.0, 'height': 800.0});
    r.zoomStep(0);
    r.goTo(20);
    await _until(() => r.visible.length == 2);
    final view = r.pageKey.currentContext!.findRenderObject()! as RenderBox;
    final x = view.localToGlobal(view.size.center(Offset.zero)).dx;
    await _mouse('move', x, 745);
    await _wait(400);
    late Rect field;
    void look(Element e) {
      if (e.widget is PageField) {
        final b = e.renderObject! as RenderBox;
        field = b.localToGlobal(Offset.zero) & b.size;
      }
      e.visitChildren(look);
    }

    WidgetsBinding.instance.rootElement!.visitChildren(look);
    await _click(field.left + 10, field.center.dy);
    await _wait(200);
    await _key('3', 20);
    await _key('3', 20);
    await _key('\r', 36);
    await _settle();
    check('a typed page', r.sheet.contains(32), r.status);
    await _key(' ', 49);
    await _settle();
    check('keys turn pages again', r.sheet.contains(34), r.status);
    await _mouse('move', x, 300);
    await _wait(900);
    await _until(() => r.words[r.visible.last]?.isNotEmpty ?? false);
    final (left, a) = r.boxes.first;
    final (_, b) = r.boxes.last;
    await _until(() => r.words[left]?.isNotEmpty ?? false);
    final w = r.words[left]!.last;
    final from = view.localToGlobal(
      Offset(a.left + (w.left + .001) * a.width, a.top + (w.top + w.bottom) / 2 * a.height),
    );
    final to = view.localToGlobal(b.center);
    await _mouse('down', from.dx, from.dy);
    for (var i = 1; i <= 8; i++) {
      final p = Offset.lerp(from, to, i / 8)!;
      await _mouse('drag', p.dx, p.dy);
    }
    await _mouse('up', to.dx, to.dy);
    check('selection crosses to the next page', r.selection.map((s) => s.page).toSet().length == 2);
    await _shot('spread');
  }

  /// Drags every edge and corner. The lower right corner shows that the method works.
  Future<void> _edges() async {
    Future<List<double>> frame() async =>
        (await Native.dev<List<Object?>>('frame'))!.cast<double>();
    final f0 = await frame();
    final w = f0[2], h = f0[3];
    final places = {
      'a tab': (260.0, 20.0),
      'empty title bar': (w - 40, 20.0),
      'bottom edge': (w / 2, h - 2),
      'top above tabs': (260.0, 1.0),
      'top above empty bar': (w - 200, 1.0),
      'top above empty bar, 3 px in': (w - 200, 3.0),
      'upper right': (w - 3, 3.0),
      'upper right, inside the curve': (w - 9, 9.0),
      'upper left': (3.0, 3.0),
      'right beside the title bar': (w - 2, 25.0),
    };
    for (final MapEntry(key: name, value: (x, y)) in places.entries) {
      final before = await frame();
      await _mouse('down', x, y);
      for (var i = 1; i <= 5; i++) {
        await _mouse('drag', x + 6.0 * i, y + 6.0 * i);
      }
      await _mouse('up', x + 30, y + 30);
      await _wait(500);
      final after = await frame();
      log('     $name: ${[for (var i = 0; i < 4; i++) (after[i] - before[i]).round()]}');
      await Native.dev<void>('resize', {'width': w, 'height': h});
      await _wait(100);
    }
  }

  /// The two page view, contents, page count, selection and settings for books of text.
  Future<void> _flow() async {
    await Native.dev<void>('resize', {'width': 1240.0, 'height': 800.0});
    final r = await _open<FlowReader>('Шолохов');
    await r.goTo((chapter: 5, offset: 0));
    await _settle();
    check('wide window: two pages', r.sheet.length == 2, r.status);
    log('     column ${r.layout!.style.size.width}, ${r.layout!.style.typeface.label}');
    await _shot('flow-spread');

    // Counting, with pages being turned now and then.
    final clock = Stopwatch()..start();
    var stall = 0, last = 0;
    final tick = Timer.periodic(const Duration(milliseconds: 2), (_) {
      final now = clock.elapsedMilliseconds;
      if (now - last > stall) stall = now - last;
      last = now;
    });
    final early = r.status;
    var turns = 0;
    while (!r.isCounted && clock.elapsed.inSeconds < 60) {
      await _wait(700);
      if (turns++ % 4 == 0) r.turn(1);
    }
    tick.cancel();
    log(
      '     first "$early", after ${clock.elapsedMilliseconds} ms "${r.status}"; longest stall $stall ms',
    );
    check('the whole book is counted', r.isCounted);

    r.goToPage(1000);
    await _wait(500);
    check('go to a page', (r.globalPage - 1000).abs() <= 1, r.status);
    final spot = r.globalPage;
    r.turn(1);
    await _wait(300);
    check('a turn moves by two', r.globalPage == spot + 2, r.status);
    r.goToPage(r.pageCount - 1);
    await _wait(500);
    check('the last page', r.globalPage + r.sheet.length == r.pageCount, r.status);

    app.run('contents');
    final all = await r.headings;
    log(
      '     ${all.length} headings: ${all.take(4).map((h) => '${h.depth} ${h.title}').join(' | ')}',
    );
    r.goToHeading(20);
    await _wait(500);
    check(
      'a heading',
      r.currentHeading >= 20 && r.sheet.contains(r.headingPage(20)! - r.globalPage + r.sheet.first),
      '${r.currentHeading} ${r.status}',
    );
    await _shot('flow-contents');
    app.run('contents');
    await _wait(300);

    // Selection from one page to the other.
    await r.goTo((chapter: 5, offset: 3000));
    await _wait(300);
    final view = r.pageKey.currentContext!.findRenderObject()! as RenderBox;
    final a = view.localToGlobal(r.origins.first + const Offset(60, 500));
    final b = view.localToGlobal(r.origins.last + const Offset(200, 130));
    await _mouse('down', a.dx, a.dy);
    for (var i = 1; i <= 6; i++) {
      final p = Offset.lerp(a, b, i / 6)!;
      await _mouse('drag', p.dx, p.dy);
    }
    await _mouse('up', b.dx, b.dy);
    final text = r.selectedText;
    check('selection across pages', text.length > 300 && !text.contains('\u00AD'), text);
    await _shot('flow-selection');
    r.clearMark();

    // Settings.
    final place = r.place;
    app.run('settings');
    for (final t in Typeface.values) {
      app.setOptions(app.options.copyWith(typeface: t));
      await _wait(400);
      await _shot('flow-${t.name}');
    }
    app.setOptions(app.options.copyWith(margins: 2, lineHeight: 1.8));
    await _wait(300);
    app.setOptions(app.options.copyWith(margins: 0, lineHeight: 1.2, hyphens: false));
    await _wait(500);
    app.setTheme('dark');
    await _wait(400);
    await _shot('flow-dark');
    app
      ..setOptions(const ReadingOptions())
      ..setTheme('system');
    await _wait(500);
    check('settings keep the place', r.place == place, r.place);
    await _key('\u001b', 53);
    check('Esc closes the panel', !app.hasSettings);
    await _key(',', 43, ['command']);
    check('Cmd+comma opens it', app.hasSettings);
    app.run('settings');

    // Counts are remembered.
    app.close(app.active!);
    await _settle();
    clock.reset();
    final again = await _open<FlowReader>('Шолохов');
    await _until(() => again.isCounted);
    log('     counted again after ${clock.elapsedMilliseconds} ms');

    final alice = await _open<FlowReader>('Alice');
    await alice.goTo((chapter: 0, offset: 0));
    await _wait(500);
    log('     Alice: ${(await alice.headings).length} headings, ${alice.sheet}, ${alice.status}');
    alice.turn(1);
    await _wait(500);
    await _shot('flow-alice');

    final pdf = await _open<PagedReader>('DER_DIE');
    final broken = <String>[];
    for (var p = 20; p < 40 && broken.isEmpty; p++) {
      pdf.goTo(p);
      await _until(() => pdf.visible.contains(p) && (pdf.words[p]?.isNotEmpty ?? false));
      broken.addAll(pdf.words[p]!.where((w) => w.joins).map((w) => w.text));
    }
    log('     words broken by lines in the PDF: $broken');
  }

  /// Book styles, on the book made by script/make_style_book.py.
  Future<void> _styles() async {
    await _until(() => app.entries.any((e) => e.path.contains('style-check')));
    await Native.dev<void>('resize', {'width': 1240.0, 'height': 800.0});
    final r = await _open<FlowReader>('style-check');
    Future<void> pages(String name) async {
      for (var c = 0; c < 4; c++) {
        await r.goTo((chapter: c, offset: 0));
        await _wait(400);
        for (var n = 0; n < 4; n++) {
          await _shot('style-$name-$c$n');
          if (r.sheet.last >= r.layout!.pages.length - 1) break;
          r.turn(1);
          await _wait(300);
        }
      }
    }

    await pages('light');
    await r.goTo((chapter: 0, offset: 0));
    await _wait(300);
    final layout = r.layout!;
    final all = layout.blocks.last;
    final text = layout.textBetween((block: 0, offset: 0), (block: all.index, offset: 9999));
    log('     copied: ${text.substring(0, 900).replaceAll('\n', ' ¶ ')}');
    app.setTheme('dark');
    await _wait(500);
    await pages('dark');
    app.setTheme('system');
    await _until(() => r.isCounted);
    log('     ${r.status}');
  }

  /// Footnotes, jumps and the way back.
  Future<void> _links() async {
    Native.copied = [];
    Future<void> click(FlowReader r, String text) async {
      final view = r.pageKey.currentContext!.findRenderObject()! as RenderBox;
      final at = r.origins;
      for (final (i, n) in r.sheet.indexed) {
        for (var y = 5.0; y < view.size.height - 20; y += 4) {
          for (var x = 0.0; x < r.layout!.style.size.width; x += 3) {
            final run = r.layout!.pages[n].linkAt(Offset(x, y));
            if (run == null || withoutHyphens(run.text).trim() != text) continue;
            final p = view.localToGlobal(at[i] + Offset(x + 1, y + 1));
            await _click(p.dx, p.dy);
            await _wait(500);
            return;
          }
        }
      }
      throw StateError('no link $text');
    }

    String noteText(FlowReader r) =>
        r.note?.content.blocks.expand((b) => b.runs).map((r) => r.text).join() ?? 'none';

    final own = await _open<FlowReader>('style-check');
    await own.goTo((chapter: 3, offset: 0));
    await _wait(400);
    // A key that nobody takes must not come back.
    var keys = 0;
    bool count(KeyEvent e) {
      keys++;
      return false;
    }

    HardwareKeyboard.instance.addHandler(count);
    await _key('\u001b', 53);
    await _wait(500);
    check('Esc with nothing open comes once', keys == 2, '$keys events');
    keys = 0;
    await _key('x', 7);
    await _wait(500);
    check('a letter comes once', keys == 2, '$keys events');
    HardwareKeyboard.instance.removeHandler(count);
    for (final link in ['1', '2', '[3]', '*']) {
      await click(own, link);
      check('note $link', own.note != null, noteText(own));
      if (link == '1') await _shot('note-own');
      await _key('\u001b', 53);
      await _wait(200);
      check('Esc closes it', own.note == null);
    }
    await click(own, 'out to the web');
    check('web link goes to the browser', Native.copied!.join() == 'https://example.com/');
    await click(own, 'the tables');
    check('jump', own.chapter == 2, '${own.status}, ${own.backLabel}');
    await _shot('note-jumped');
    await _key('[', 33, ['command']);
    await _wait(400);
    check('back', own.chapter == 3 && own.backLabel == null, own.status);

    final r = await _open<FlowReader>('Шолохов');
    for (var c = 5; c < 20; c++) {
      await r.goTo((chapter: c, offset: 0));
      final block = r.layout!.blocks.where((b) => b.pieces.any((p) => p.run.note)).firstOrNull;
      if (block == null) continue;
      await r.goTo((chapter: c, offset: block.start));
      await _wait(400);
      final run = [
        for (final p in r.sheet)
          for (final s in r.layout!.pages[p].slices)
            for (final p in s.block.pieces)
              if (p.run.note) p.run,
      ].first;
      await click(r, run.text.trim());
      check('note of the real book', r.note != null, '${run.text}: ${noteText(r)}');
      await _shot('note-real');
      break;
    }
    Native.copied = null;
  }

  /// Scrolls for a while and reports the worst gap between frames.
  Future<String> _ride(Reader r, double speed, {int ms = 2500}) async {
    final gaps = <double>[];
    Duration? last;
    final clock = Stopwatch()..start();
    while (clock.elapsedMilliseconds < ms) {
      WidgetsBinding.instance.scheduleFrame();
      await WidgetsBinding.instance.endOfFrame;
      final now = clock.elapsed;
      if (last != null) {
        gaps.add((now - last).inMicroseconds / 1000);
        r.panBy(Offset(0, -speed * (now - last).inMicroseconds / 1e6));
      }
      last = now;
    }
    gaps.sort();
    return 'frame median ${gaps[gaps.length ~/ 2].toStringAsFixed(1)}, '
        '99% ${gaps[(gaps.length * .99).floor()].toStringAsFixed(1)}, '
        'worst ${gaps.last.toStringAsFixed(1)} ms';
  }

  Future<void> _scrollText() async {
    final r = await _open<FlowReader>('Шолохов');
    r.setPages(scroll: false);
    await r.goTo((chapter: 6, offset: 4000));
    await _until(() => r.isCounted, seconds: 40);
    // Page mode must not move by anything but whole pages.
    final page = r.place;
    final moved = [r.panBy(const Offset(0, -300)), r.panBy(const Offset(0, 300))];
    r.slide(300);
    await _wait(200);
    check('pages do not scroll', !moved.contains(true) && r.place == page);

    final first = r.layout!.pages[r.page].text;
    r.setPages(scroll: true);
    await _wait(300);
    check('the place survives going to scroll', r.place == page, r.status);
    await _shot('scroll-text');
    r.setPages(scroll: false);
    await _wait(200);
    check('and back', r.place == page && r.layout!.pages[r.page].text == first, r.status);

    r.setPages(scroll: true);
    await _wait(300);
    r.turn(1);
    await _wait(700);
    check('space goes a screen down', r.place.offset > page.offset, '$page ${r.place}');
    final from = r.globalPage;
    log('     ${await _ride(r, 1500)}');
    log('     ${await _ride(r, 9000)}');
    check('goes on through chapters', r.chapter > page.chapter, '$from ${r.status}');
    await _wait(200);
    final there = r.place;
    r.setPages(scroll: false);
    await _wait(300);
    final shownPage = r.layout!.pages[r.page];
    check(
      'pages show the scrolled place',
      r.chapter == there.chapter && r.layout!.pageAt(there.offset) == r.page && r.place == there,
      '${r.status} ${shownPage.start}',
    );
    r.setPages(scroll: true);
    await _wait(300);
    check('scroll finds it again', r.place == there);
    log('     up: ${await _ride(r, -9000)}');
    r.goToPage(200);
    await _wait(500);
    check('a typed page', (r.globalPage - 200).abs() <= 1, r.globalPage);
    r.goToHeading(10);
    await _wait(500);
    check('a heading', r.currentHeading == 10, '${r.currentHeading}');
    r.goToPage(r.pageCount - 1);
    await _wait(800);
    r.panBy(const Offset(0, -100000));
    await _wait(500);
    check('the end', r.progress == 1 && !r.panBy(const Offset(0, -50)), r.status);
    r.setPages(scroll: false);
  }

  Future<void> _fixed() async {
    final r = await _open<PagedReader>('fixed-check');
    log('     ${r.sizes.map((s) => '${s.width.round()}x${s.height.round()}').toList()}');
    log('     ${(await r.headings).map((h) => h.title).toList()}');
    r.setPages(spread: Spread.two, scroll: false);
    r.goToPage(0);
    await _until(() => r.visible.contains(0));
    await _shot('fixed-0');
    r.turn(1);
    await _until(() => r.visible.contains(1) && (r.words[1]?.isNotEmpty ?? false));
    check('two pages side by side', r.visible.length == 2, r.status);
    log('     ${r.words[1]!.take(12).map((w) => w.text).join(' ')}');
    await _shot('fixed-1');
    r.zoomBy(3, const Offset(300, 300));
    await _until(() => r.details.length == r.visible.length);
    await _wait(300);
    await _shot('fixed-zoom');
    r.zoomStep(0);
    r.turn(1);
    await _until(() => r.visible.contains(3));
    r.goToPage(1);
    await _until(() => r.visible.contains(1));
    await _shot('fixed-3');
    r.goToPage(4);
    await _until(() => r.visible.contains(4));
  }

  Future<void> _unlock() async {
    await app.openBook(_book('locked-check'));
    final tab = app.active!;
    await _until(() => tab.isLocked);
    check('asks for a password', tab.isLocked && !tab.isRefused);
    await _shot('locked');
    app.unlock(tab, 'wrong');
    await _until(() => tab.isRefused);
    check('refuses a wrong one', tab.isRefused && tab.reader == null);
    await _shot('locked-wrong');
    app.unlock(tab, 'book');
    await _until(() => tab.reader != null);
    check('opens', tab.reader?.pageCount == 1 && !tab.isLocked);
    await _shot('locked-open');
  }

  Future<void> _fixedLinks() async {
    final r = await _open<PagedReader>('fixed-check');
    r.setPages(spread: Spread.one, scroll: false);
    Offset at(double x, double y) {
      final box = r.boxes.first.$2;
      return box.topLeft + Offset(x / 800 * box.width, y / 1000 * box.height);
    }

    Future<void> show(int page) async {
      r.goToPage(page);
      await _until(() => r.visible.contains(page));
      await _wait(200);
    }

    await show(1);
    final word = r.words[1]!.firstWhere((w) => w.text == 'last');
    r.tap(at((word.left + word.right) * 400, (word.top + word.bottom) * 500));
    check('a link in the text', r.page == 4, '${r.status}, ${r.backLabel}');
    r.goBack();
    check('back', r.page == 1);
    await show(2);
    r.tap(at(20, 20));
    check('no link beside it', r.page == 2);
    r.tap(at(400, 300));
    check('a link over the picture', r.page == 1, r.status);
  }

  /// Leaves two books for others until they are put to rest, and comes back.
  Future<void> _rest() async {
    final pdf = await _open<PagedReader>('Lamzin');
    pdf.setPages(spread: Spread.one, scroll: false);
    pdf.goToPage(120);
    await _until(() => pdf.visible.contains(120));
    pdf.zoomBy(3, const Offset(500, 500));
    await _until(() => pdf.isSharp);
    final box = pdf.boxes.first.$2;
    final text = await _open<FlowReader>('Шолохов');
    text.goToHeading(30);
    await _wait(800);
    final place = text.place, before = text.status;
    for (final other in ['Bonsai', 'sample1', 'Alice']) {
      await app.openBook(_book(other));
      await _until(() => app.active?.reader != null);
      await _wait(300);
    }
    check('both rest', app.tabs.where((t) => t.reader != null).length == 3);
    var clock = Stopwatch()..start();
    app.select(app.tabs.firstWhere((t) => t.entry == _book('Lamzin')));
    await _until(() => app.active?.reader != null);
    final again = app.active!.reader! as PagedReader;
    await again.ready;
    final ms = clock.elapsedMilliseconds;
    await _until(() => again.isSharp);
    final now = again.boxes.first.$2;
    check(
      'PDF comes back',
      again.page == 120 && (now.topLeft - box.topLeft).distance < 2,
      '$ms ms, $box $now',
    );
    clock = Stopwatch()..start();
    app.select(app.tabs.firstWhere((t) => t.entry == _book('Шолохов')));
    await _until(() => app.active?.reader != null);
    final back = app.active!.reader! as FlowReader;
    await back.ready;
    check(
      'text comes back',
      back.place == place,
      '${clock.elapsedMilliseconds} ms, $before / ${back.status}',
    );
  }

  /// A long text once all its pages are known.
  Future<void> _quiet() async {
    final r = await _open<FlowReader>('Шолохов');
    final done = await _until(() => r.isCounted, seconds: 70);
    check('counted', done, r.status);
    await _idle('text, counted');
  }

  Future<double> _usage(String what) async {
    final [memory, cpu] = (await Native.dev<List<Object?>>('usage'))!.cast<double>();
    log('     ${what.padRight(34)} ${memory.round()} MB');
    return cpu;
  }

  /// Turns nothing and waits, to see what is used while idle.
  Future<void> _idle(String what) async {
    await _wait(1500);
    _isResting = true;
    await _wait(300);
    final before = await _usage(what);
    await _wait(6000);
    final [_, after] = (await Native.dev<List<Object?>>('usage'))!.cast<double>();
    _isResting = false;
    log('     ${'  processor time in 6 s'.padRight(34)} ${(after - before).toStringAsFixed(1)} ms');
  }

  Future<void> _closeAll() async {
    for (final t in [...app.tabs]) {
      app.close(t);
      await _wait(20);
    }
    app.select(null);
    await _wait(3000);
  }

  Future<void> _memory() async {
    final all = [for (final t in app.tabs) t.entry];
    await _closeAll();
    await _idle('gallery');
    await _open<PagedReader>('Bonsai');
    await _idle('one PDF');
    for (final e in all) {
      await app.openBook(e);
      await _until(() => app.active?.reader != null || app.active?.error != null);
      await app.active?.reader?.ready;
      await _wait(600);
      await _usage('+ ${e.path.split('/').last.split(' ').first}');
    }
    await _idle('all in tabs');
    await _closeAll();
    await _idle('all closed');
  }

  Future<void> _manyPages() async {
    await _closeAll();
    await _usage('gallery');
    final r = await _open<PagedReader>('Lamzin');
    r.goToPage(0);
    await _until(() => r.visible.contains(0));
    r.zoomBy(4, const Offset(400, 300));
    final clock = Stopwatch()..start();
    var n = 0;
    while (n < 300 && clock.elapsed.inSeconds < 60) {
      final from = r.page;
      r.turn(1);
      if (r.page == from) r.goToPage(0);
      await _until(() => r.visible.firstOrNull == r.sheet.first && r.isSharp);
      if (++n % 60 == 0) await _usage('$n sheets at 400 %');
    }
    log('     $n sheets in ${clock.elapsed.inSeconds} s, ${r.pageCount} pages');
    await _usage('at the end');
    r.zoomStep(0);
    await _wait(1000);
    await _usage('back at 100 %');
    await _closeAll();
    await _usage('closed');
  }

  Future<void> _broken() async {
    await _wait(3000);
    for (final t in app.tabs.where((t) => t.entry.id < 0 || t.error != null)) {
      log('     ${t.entry.book.title}: ${t.error}');
    }
    check(
      'no broken file in the library',
      app.entries.every((e) => !e.path.contains('broken/') || e.path.contains('deep')),
    );
    final tab = app.tabs.where((t) => t.entry.id < 0).lastOrNull;
    if (tab == null) return;
    app.select(tab);
    await _shot('broken');
  }

  Future<void> _look() async {
    final r = await _open<FlowReader>('Шолохов');
    await r.goTo((chapter: 6, offset: 4000));
    r.setPages(scroll: true);
    await _wait(800);
    await _shot('look-1');
    r.panBy(const Offset(0, -900));
    await _wait(300);
    await _shot('look-2');
    app.setPaper(isFlow: r.isFlow, to: Paper.sepia);
    await _shot('look-3');
    app.setPaper(isFlow: r.isFlow, to: Paper.auto);
    final a = await _open<FlowReader>('Alices');
    a.setPages(scroll: true);
    await a.goTo((chapter: 2, offset: 0));
    a.panBy(const Offset(0, 300));
    await _wait(500);
    await _shot('look-4');
  }

  Future<void> _scrollPages() async {
    for (final part in ['Bonsai', 'sample1']) {
      final r = await _open<PagedReader>(part);
      r.setPages(scroll: false, spread: Spread.one);
      r.goToPage(3);
      await _wait(400);
      final page = r.page;
      check('$part: pages do not scroll', !r.panBy(const Offset(0, -300)) && r.page == page);
      r.setPages(scroll: true);
      await _until(() => r.visible.every(r.faces.containsKey));
      check('$part: same page', r.page == page, r.status);
      r.panBy(const Offset(0, -150));
      final there = r.place;
      r.setPages(scroll: false);
      await _wait(300);
      check('$part: back', r.page == there.chapter && r.place == there, '$there');
      r.setPages(scroll: true);
      await _until(() => r.visible.every(r.faces.containsKey));
      check('$part: and again', r.place == there, '${r.place}');
      await _shot('scroll-$part');
      log(
        '     $part ${await _ride(r, 2500, ms: 2000)}, ${r.status}, ${r.faces.length} pages kept',
      );
      r.zoomBy(2, const Offset(500, 300));
      await _wait(700);
      check('$part: zoom is sharp', r.visible.every(r.details.containsKey), r.status);
      r.zoomStep(0);
      r.setPages(scroll: false, spread: Spread.unset);
    }
  }

  Future<void> _papers() async {
    final alice = await _open<FlowReader>('Alices');
    await alice.goTo((chapter: 2, offset: 0));
    for (final paper in [Paper.sepia, Paper.gray, Paper.black]) {
      app.setPaper(isFlow: alice.isFlow, to: paper);
      await _shot('text-${paper.name}');
    }
    final pdf = await _open<PagedReader>('Lamzin');
    pdf.goToPage(4);
    await _wait(500);
    check('pages have a paper of their own', app.paperOf(pdf) == Paper.white);
    for (final paper in [Paper.sepia, Paper.gray, Paper.black]) {
      app.setPaper(isFlow: pdf.isFlow, to: paper);
      await _shot('pages-${paper.name}');
    }
    final before = <double>[];
    for (final paper in [Paper.white, Paper.black]) {
      app.setPaper(isFlow: pdf.isFlow, to: paper);
      await _wait(200);
      final clock = Stopwatch()..start();
      for (var i = 0; i < 10; i++) {
        pdf.turn(i.isEven ? 1 : -1);
        WidgetsBinding.instance.scheduleFrame();
        await WidgetsBinding.instance.endOfFrame;
      }
      before.add(clock.elapsedMicroseconds / 10000);
    }
    log(
      '     a turn: white ${before[0].toStringAsFixed(1)}, black ${before[1].toStringAsFixed(1)} ms',
    );
    app.setPaper(isFlow: alice.isFlow, to: Paper.auto);
    app.setPaper(isFlow: pdf.isFlow, to: Paper.white);
    app.run('settings');
    await _shot('settings-papers');
    app.run('settings');
  }

  /// A footnote of an FB2 book, and the button that leads to it.
  Future<void> _goToNote() async {
    final r = await _open<FlowReader>('notes-check');
    rust.Run? run;
    await _until(() {
      run = r.layout?.blocks
          .expand((b) => b.pieces)
          .map((p) => p.run)
          .where((r) => r.note)
          .firstOrNull;
      return run != null;
    });
    final from = r.place;
    await r.follow(run!, r.chapter, const Offset(300, 200));
    await _wait(300);
    check(
      'FB2 note',
      r.note != null,
      r.note?.content.blocks.expand((b) => b.runs).map((r) => r.text).join(),
    );
    await _shot('note-fb2');
    final view = r.pageKey.currentContext!;
    Element? button;
    void find(Element e) {
      if (e.widget case Text(data: 'Go to Note')) button = e;
      e.visitChildren(find);
    }

    (view.findRootAncestorStateOfType<State<WidgetsApp>>()!.context as Element).visitChildren(find);
    final box = button!.findRenderObject()! as RenderBox;
    final at = box.localToGlobal(box.size.center(Offset.zero));
    await _click(at.dx, at.dy);
    await _wait(500);
    check('Go to Note', r.chapter != from.chapter, '${r.status}, ${r.backLabel}');
    await _shot('note-there');
    r.goBack();
    await _wait(300);
    check('back', r.place == from);
  }

  /// Opens and closes one footnote many times, and tells what happened when it fails.
  Future<void> _notes() async {
    final r = await _open<FlowReader>('style-check');
    await r.goTo((chapter: 3, offset: 0));
    await _wait(500);
    final events = <String>[];
    void pointer(PointerEvent e) => events.add(
      '${e.runtimeType} ${e.position.dx.round()},${e.position.dy.round()} b${e.buttons}',
    );
    bool key(KeyEvent e) {
      events.add('${e.runtimeType}');
      return false;
    }

    GestureBinding.instance.pointerRouter.addGlobalRoute(pointer);
    HardwareKeyboard.instance.addHandler(key);
    final view = r.pageKey.currentContext!.findRenderObject()! as RenderBox;
    Offset? spot;
    for (var y = 5.0; spot == null && y < 300; y += 2) {
      for (var x = 0.0; spot == null && x < 500; x += 2) {
        final at = Offset(x, y);
        if (r.layout!.pages.first.linkAt(at)?.note ?? false) {
          spot = view.localToGlobal(r.origins.first + at + const Offset(1, 1));
        }
      }
    }
    var failures = 0;
    for (var i = 0; i < 60; i++) {
      events.clear();
      await _click(spot!.dx, spot.dy);
      final hasOpened = await _until(() => r.note != null, seconds: 1);
      await _wait(60);
      final stays = r.note != null;
      await _key('\u001b', 53);
      final hasClosed = await _until(() => r.note == null, seconds: 1);
      if (hasOpened && stays && hasClosed) continue;
      failures++;
      log('     $i opened $hasOpened stays $stays closed $hasClosed');
      log('       ${await Native.dev<String>('state')}  want ${spot.dx},${spot.dy}');
      log('       ${events.join(' | ')}');
      r.closeNote();
      await _wait(200);
    }
    GestureBinding.instance.pointerRouter.removeGlobalRoute(pointer);
    HardwareKeyboard.instance.removeHandler(key);
    check('60 times', failures == 0, '$failures failures');
  }

  /// A big book in the fonts it brings, counted from nothing.
  Future<void> _original() async {
    final r = await _open<FlowReader>('Шолохов');
    await r.goTo((chapter: 6, offset: 4000));
    app.setOptions(app.options.copyWith(typeface: Typeface.original));
    await _wait(300);
    final clock = Stopwatch()..start();
    var last = 0, stall = 0;
    final tick = Timer.periodic(const Duration(milliseconds: 2), (_) {
      final now = clock.elapsedMilliseconds;
      if (now - last > stall) stall = now - last;
      last = now;
    });
    await _until(() => r.isCounted, seconds: 90);
    tick.cancel();
    log('     counted in ${clock.elapsedMilliseconds} ms, stall $stall ms, ${r.status}');
    await _shot('original');
    app.run('settings');
    await _wait(500);
    await _shot('settings');
    app.run('settings');
  }

  Future<void> _counted() async {
    final r = await _open<FlowReader>('Шолохов');
    final clock0 = Stopwatch()..start();
    var last = 0, stall = 0;
    final tick = Timer.periodic(const Duration(milliseconds: 2), (_) {
      final now = clock0.elapsedMilliseconds;
      if (now - last > stall) stall = now - last;
      last = now;
    });
    await _until(() => r.isCounted, seconds: 90);
    tick.cancel();
    log('     counted in ${clock0.elapsedMilliseconds} ms, longest stall $stall ms');
    app.close(app.active!);
    await _settle();
    final clock = Stopwatch()..start();
    final again = await _open<FlowReader>('Шолохов');
    await _until(() => again.isCounted);
    log('     counted again after ${clock.elapsedMilliseconds} ms, ${again.status}');
  }

  Future<void> _locked() async {
    log('     tab: ${app.active?.error}, notice: ${app.notice}');
    await _wait(300);
    await _shot('locked');
  }

  Future<void> _theme() async {
    for (final t in ['Dark', 'Light', 'System', 'Dark']) {
      app.run('theme$t');
      await _wait(300);
      await _settle();
      log('     $t');
    }
    app.select(null);
    await _wait(200);
    await _capture('${app.folder}/theme-dark.png');
    app.run('themeLight');
    await _wait(300);
    await _capture('${app.folder}/theme-light.png');
    app.run('themeDark');
  }

  /// Where the app came up.
  Future<void> _last() async {
    log(
      '     theme ${app.theme}, active ${app.active?.entry.book.title}, ${app.active?.reader?.status}',
    );
    log(
      '     zoom ${app.active?.reader?.look.zoom}, other tabs opened: ${app.tabs.where((t) => t.reader != null && t != app.active).length} of ${app.tabs.length}',
    );
    await _shot('last-${app.active?.entry.id ?? 'home'}');
  }

  /// Stops in the middle of the book whose name comes as `book=...`.
  Future<void> _leave() async {
    final part = parts.firstWhere((p) => p.startsWith('book=')).substring(5);
    if (part == 'home') return app.select(null);
    await app.openBook(_book(part));
    await _until(() => app.active?.reader != null);
    await _settle();
    final r = app.active!.reader!;
    for (var i = 0; i < 3; i++) {
      r.turn(1);
      await _wait(150);
    }
    log('     left ${app.active!.entry.book.title}, ${r.status}');
  }

  /// Files opened from outside while this runs: first a wrong one, then the right one.
  Future<void> _locate() async {
    final gone = app.entries.where((e) => e.isMissing).firstOrNull;
    if (gone == null) return check('a missing book', false);
    log('     missing: ${gone.book.title} ${gone.place}');
    final files = <PickedFile>[];
    Native.onOpenFiles = (f) async => files.addAll(f);
    File('${app.folder}/waiting.txt').writeAsStringSync('');
    check('files arrive in a running app', await _until(() => files.length > 1), files.length);
    await app.locateAt(gone, files[0]);
    check('a different book is refused', gone.isMissing && app.notice != null, app.notice);
    await app.locateAt(gone, files[1]);
    await _until(() => app.active?.reader != null);
    check('the right file is accepted', !gone.isMissing && app.active?.entry == gone);
    check('and the place is kept', app.active!.reader!.place == gone.place, gone.place);
  }

  Future<void> _full() async {
    await _open<FlowReader>('Alice');
    await Native.dev<void>('fullScreen');
    await _wait(1800);
    await _shot('full');
    log('     title bar ${app.titleBar}');
    await _click(30, app.titleBar.height / 2);
    check('home button in full screen', app.active == null);
    await Native.dev<void>('fullScreen');
    await _wait(1800);
    log('     title bar ${app.titleBar}');
    await _click(app.titleBar.lights + 30, app.titleBar.height / 2);
    await _click(app.titleBar.lights + 90, app.titleBar.height / 2);
    check('tabs work after it', app.active == app.tabs.first);
  }

  /// Each shortcut many times, to tell a lost key from a slow one.
  Future<void> _keys() async {
    app.select(null);
    var lost = 0, slow = 0;
    for (var i = 0; i < 40; i++) {
      final before = app.active;
      await Native.dev<void>('key', {
        'text': '\t',
        'code': 48,
        'flags': ['control'],
      });
      final clock = Stopwatch()..start();
      if (!await _until(() => app.active != before, seconds: 1)) lost++;
      if (clock.elapsedMilliseconds > slow) slow = clock.elapsedMilliseconds;
      await _wait(60);
    }
    check('40 times Ctrl+Tab', lost == 0, 'lost $lost, slowest $slow ms');
  }

  Future<void> _missing() async {
    await _list();
    app.select(null);
    final gone = app.entries.where((e) => e.isMissing).firstOrNull;
    if (gone == null) return check('a missing book', false);
    await _shot('missing');
    await app.openBook(gone);
    await _until(() => app.lost != null, seconds: 2);
    check('asks about the file', app.lost == gone && app.tabs.every((t) => t.entry != gone));
    await _shot('lost');
    await app.remove(gone);
    check('removed', !app.entries.contains(gone) && app.lost == null);
  }
}
