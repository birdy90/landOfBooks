part of '../app_model.dart';

/// The open tabs, the halves of a split window, and which books stay in memory.
mixin _Tabs on _Model, _Settings, _Progress {
  void select(BookTab? tab) {
    // Going anywhere leaves the page of hidden books.
    if (isManaging) {
      isManaging = false;
      notifyListeners();
    }
    if (active == tab) return;
    // A field of the page or gallery that goes away must not keep the keyboard.
    if (_isTyping) keys.requestFocus();
    final before = visible, previous = active;
    active = tab;
    if (tab != null) sides.show(tab);
    previous?.reader?.isNoting = false;
    previous?.reader?.clearFound();
    openNote = null;
    _leave(before);
    _restOthers();
    notifyListeners();
    _saveActive();
    if (tab == null) {
      unawaited(checkFiles());
    } else {
      for (final t in visible) {
        unawaited(_openReader(t));
      }
      _saveLayoutSoon();
    }
  }

  /// The pointer went down on one half of a split window, or scrolled it.
  void focus(BookTab tab) {
    if (active == tab) return;
    // The search moves over to this book, and leaves the keyboard to its pages.
    searchTakesKeys = false;
    select(tab);
  }

  /// Lets the books that went off the screen give up what only the screen needs.
  void _leave(List<BookTab> before) {
    final after = visible;
    for (final t in before) {
      if (after.contains(t)) continue;
      t._leftAt = DateTime.now();
      t.reader?.relax();
      t.reader?.isNoting = false;
      t.reader?.clearFound();
    }
  }

  void _saveActive() {
    final tab = active;
    final isKept = tab != null && tab.entry.id > 0;
    _db.setSetting(key: 'activeBook', value: isKept ? '${tab.entry.id}' : '');
    final kept = [
      for (final t in tabs)
        if (t.entry.id > 0) t,
    ];
    _db.setSetting(key: 'activeTab', value: isKept ? '${kept.indexOf(tab)}' : '');
  }

  void _step(int delta) {
    final all = [null, ...tabs];
    select(all[(all.indexOf(active) + delta) % all.length]);
  }

  void close(BookTab tab) {
    final index = tabs.indexOf(tab);
    if (index < 0) return;
    final before = visible;
    // The next one of its side, else the one before.
    final side = tabs.where((t) => t.isRight == tab.isRight).toList();
    final at = side.indexOf(tab);
    final next = at + 1 < side.length ? side[at + 1] : (at > 0 ? side[at - 1] : null);
    final wasFront = sides.front(tabs, isRight: tab.isRight) == tab;
    final wasLast = sides.isRightLast;
    tabs.removeAt(index);
    if (wasFront && next != null) {
      sides.show(next);
      sides.isRightLast = wasLast;
    }
    _promote(tab);
    if (active == tab) {
      active = null;
      // With two books on screen, the other one is still there to stay with.
      final toGallery = closesToGallery && before.length < 2;
      final to = toGallery ? null : next ?? sides.front(tabs, isRight: !tab.isRight);
      if (to != null) select(to);
      if (to == null) {
        _saveActive();
        unawaited(checkFiles());
      }
    }
    if (tabs.isEmpty) sides.isRightLast = false;
    _leave([
      for (final t in before)
        if (t != tab) t,
    ]);
    for (final t in visible) {
      unawaited(_openReader(t));
    }
    notifyListeners();
    _saveTabs();
    _putAway(tab);
  }

  @override
  void _closeAll(Entry entry) {
    // The second views go first, so that none of them takes over the place.
    final all = tabs.where((t) => t.entry == entry).toList();
    for (final t in [...all.where((t) => t.own != null), ...all.where((t) => t.own == null)]) {
      close(t);
    }
  }

  /// The view that held the book's place is closed: another one holds it from now on.
  void _promote(BookTab closed) {
    final entry = closed.entry;
    if (closed.own != null) return;
    final heir = tabs.where((t) => t.entry == entry).firstOrNull;
    final place = heir?.own;
    if (heir == null || place == null) return;
    heir.own = null;
    entry.look = heir.ownLook ?? entry.look;
    _moved(entry, place, heir.reader?.progress ?? entry.progress);
  }

  /// Done once the reader and the access to the file are let go.
  Future<void> _putAway(BookTab tab) {
    final done = Completer<void>();
    final reader = tab.reader, path = tab._path;
    tab.reader = null;
    tab._path = null;
    // The view still paints from the reader until the next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      reader?.dispose();
      done.complete(path == null ? null : Native.release(path));
      _tidy?.cancel();
      _tidy = Timer(const Duration(seconds: 1), releaseMemory);
    });
    WidgetsBinding.instance.scheduleFrame();
    return done.future;
  }

  Timer? _tidy;

  /// Books behind the current one that stay open, and for how long. The others keep only
  /// their tabs and come back at the same place.
  static const _awake = 2, _rest = Duration(minutes: 5);
  Timer? _resting;

  void _restOthers() {
    _resting?.cancel();
    final now = DateTime.now();
    final shown = visible;
    final open = [
      for (final t in tabs)
        if (!shown.contains(t) && t.reader != null && !t._hasPassword) t,
    ]..sort((a, b) => b._leftAt.compareTo(a._leftAt));
    for (final (i, t) in open.indexed) {
      if (i < _awake && now.difference(t._leftAt) < _rest) continue;
      _putAway(t);
    }
    if (open.any((t) => t.reader != null)) _resting = Timer(_rest, _restOthers);
  }

  void moveTab(BookTab tab, int to) {
    final from = tabs.indexOf(tab);
    if (from == to || from < 0) return;
    tabs
      ..removeAt(from)
      ..insert(to, tab);
    notifyListeners();
    _saveTabs();
  }

  /// Puts a tab on the left or the right, before the [at]th tab of that side or last.
  void moveToSide(BookTab tab, {required bool isRight, int? at}) {
    if (!tabs.contains(tab) || tab.isRight == isRight) return;
    final before = visible;
    tabs.remove(tab);
    final side = tabs.where((t) => t.isRight == isRight).toList();
    tabs.insert(at != null && at < side.length ? tabs.indexOf(side[at]) : tabs.length, tab);
    tab.isRight = isRight;
    // What was on screen on the side it left stays there; the tab comes to the front.
    if (active != null) {
      openNote = null;
      active = tab;
      sides.show(tab);
    }
    _leave(before);
    _restOthers();
    for (final t in visible) {
      unawaited(_openReader(t));
    }
    notifyListeners();
    _saveTabs();
    _saveActive();
  }

  void setShare(double to, {bool isKept = false}) {
    sides.share = to;
    notifyListeners();
    if (isKept) _db.setSetting(key: 'splitShare', value: to.toStringAsFixed(3));
  }

  @override
  void _saveTabs() {
    _db.setTabs(
      ids: Int64List.fromList([
        for (final t in tabs)
          if (t.entry.id > 0) t.entry.id,
      ]),
    );
    _saveLayout();
  }

  Timer? _layoutSoon;

  /// Not for every turned page of a second view.
  void _saveLayoutSoon() => _layoutSoon ??= Timer(const Duration(milliseconds: 300), _saveLayout);

  void _saveLayout() {
    _layoutSoon?.cancel();
    _layoutSoon = null;
    _db.setSetting(key: 'tabLayout', value: writeLayout(tabs, sides));
  }

  Future<void> saved() async {
    if (_layoutSoon != null) _saveLayout();
    await _saving;
  }
}
