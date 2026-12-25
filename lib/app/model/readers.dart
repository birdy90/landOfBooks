part of '../app_model.dart';

/// Opening the books of the tabs, and the files behind them.
mixin _Readers on _Model, _Settings, _Progress, _Tabs, _Marks {
  /// The book on screen when the app quit, and which of the tabs it was in.
  int? _last;
  int? _lastTab;

  /// Goes back to it. The gallery stays if it was there, or if the file is gone.
  Future<void> restoreLast() async {
    var tab = tabs.where((t) => t.entry.id == _last).firstOrNull;
    // A book can be in two tabs.
    final at = _lastTab;
    if (at != null && at >= 0 && at < tabs.length && tabs[at].entry.id == _last) tab = tabs[at];
    if (tab == null) return;
    sides.show(tab);
    final shown = sides.visible(tabs, tab);
    final ids = {for (final t in shown) t.entry.id};
    // Not again right after the app died on it.
    var isSafe = true;
    for (final id in ids) {
      isSafe &= await _db.beginRestore(id: id);
    }
    if (!isSafe) return;
    active = tab;
    try {
      await Future.wait([for (final t in shown) _openReader(t, isLaunch: true)]);
    } finally {
      // Its pages are drawn after it has opened.
      Timer(const Duration(seconds: 5), () {
        for (final id in ids) {
          unawaited(_db.endRestore(id: id));
        }
      });
    }
  }

  /// Long enough for the largest book on a slow disk.
  static const _patience = Duration(seconds: 30);

  @override
  Future<void> _openReader(BookTab tab, {bool isLaunch = false, String? password}) async {
    final entry = tab.entry;
    if (tab.reader != null || tab._isOpening || entry.id < 0 || _moving.contains(entry)) return;
    // Asked already, and only the user can go on.
    if (tab.isLocked && password == null) return;
    tab._isOpening = true;
    tab.error = null;
    if (password != null) notifyListeners();
    try {
      final path = await _access(entry);
      if (path == null && isLaunch) {
        if (tab == active) active = null;
        return;
      }
      if (path == null) {
        // The tab goes away; the gallery offers to find the file.
        close(tab);
        lost = entry;
        return;
      }
      tab._path = path;
      final place = tab.own ?? entry.place, look = tab.ownLook ?? entry.look;
      final opening = Reader.open(entry.book, path, place, look, options, (
        load: (setup) => _db.pageCount(id: entry.id, setup: setup),
        save: (setup, pages) => _db.setPageCount(id: entry.id, setup: setup, pages: pages),
      ), password: password, crop: entry.crop, reflow: entry.reflow);
      final reader = await opening.timeout(
        _patience,
        onTimeout: () {
          opening.then((late) => late.dispose(), onError: (_) {});
          throw 'It takes too long to open. The file may be damaged.';
        },
      );
      tab.isLocked = tab.isRefused = false;
      tab._hasPassword = password != null;
      if (!tabs.contains(tab)) {
        reader.dispose();
        await _letGo(tab);
        return;
      }
      reader.onMoved = (place, progress) {
        if (tab.own == null) return _moved(entry, place, progress);
        tab.own = place;
        _saveLayoutSoon();
      };
      reader.onLook = (look) {
        // Pages and scrolled text have different things around them.
        if (tab.own != null) {
          tab.ownLook = look;
          return notifyListeners();
        }
        entry.look = look;
        // Pages and scrolled text have different things around them.
        notifyListeners();
        _db.setView(
          id: entry.id,
          zoom: look.zoom,
          spread: look.spread,
          coverAlone: look.coverAlone,
          scroll: look.scroll,
          panX: look.pan.dx,
          panY: look.pan.dy,
        );
      };
      reader.marks = await _db.marks(book: entry.id);
      // The way back through reflowed text is not the way through its pages.
      if (reader is! ReflowReader) {
        if (tab.own == null) reader.jumps.addAll(entry.jumps);
        reader.onJumps = (jumps) {
          if (tab.own != null) return;
          entry.jumps = [...jumps];
          _db.setJumps(id: entry.id, jumps: writeJumps(jumps));
        };
      }
      if (reader is PagedReader) reader.chosenGap = pageGap;
      tab.reader = reader;
      // Options may have changed while the book was opening.
      if (reader is FlowReader) unawaited(reader.setOptions(options));
    } catch (e) {
      if (e case OpenError(kind: OpenFailure.locked)) {
        tab.isLocked = true;
        tab.isRefused = password != null;
      } else {
        tab.error = messageOf(e);
      }
      await _letGo(tab);
    } finally {
      tab._isOpening = false;
      _restOthers();
      notifyListeners();
    }
  }

  Future<void> _letGo(BookTab tab) async {
    final path = tab._path;
    tab._path = null;
    if (path != null) await Native.release(path);
  }

  /// Opens access to the file, wherever it is now. Null when it is gone.
  @override
  Future<String?> _access(Entry entry) async {
    final file = await Native.resolve(await _db.bookmark(id: entry.id));
    entry.isMissing = file == null;
    if (file == null) return null;
    if (file.bookmark != null || file.path != entry.path) {
      final bookmark = file.bookmark ?? await _db.bookmark(id: entry.id);
      await _db.setFile(id: entry.id, path: file.path, bookmark: bookmark);
      entry.path = file.path;
    }
    return file.path;
  }

  @override
  Future<bool> _find(Entry entry) async {
    final path = await _access(entry);
    if (path != null) await Native.release(path);
    return path != null;
  }

  /// Marks books whose files are gone.
  @override
  Future<void> checkFiles() async {
    var changed = false;
    for (final e in [...entries]) {
      final was = e.isMissing;
      await _find(e);
      changed |= was != e.isMissing;
    }
    if (changed) notifyListeners();
  }

  /// Crops or reflows the pages of the book on screen, which opens it anew.
  Future<void> setReadingMode({bool? crop, bool? reflow}) async {
    final current = active;
    if (current == null || current.reader == null) return;
    final entry = current.entry
      ..crop = crop ?? current.entry.crop
      ..reflow = reflow ?? current.entry.reflow;
    unawaited(_db.setReadingMode(id: entry.id, crop: entry.crop, reflow: entry.reflow));
    openNote = null;
    showPanel(null);
    for (final tab in tabs.where((t) => t.entry == entry)) {
      // The password was not kept, so it is asked for again.
      tab.isLocked = tab._hasPassword;
      _putAway(tab);
    }
    notifyListeners();
    await Future.wait([
      for (final t in visible)
        if (t.entry == entry) _openReader(t),
    ]);
  }

  /// The way out for a book that did not open reflowed.
  Future<void> turnOffReflow(BookTab tab) async {
    final entry = tab.entry..reflow = false;
    unawaited(_db.setReadingMode(id: entry.id, crop: entry.crop, reflow: false));
    tab.error = null;
    notifyListeners();
    await _openReader(tab);
  }
}
