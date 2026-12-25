part of '../app_model.dart';

/// Bringing books into the library and into tabs.
mixin _Books on _Model, _Settings, _Covers, _Tabs, _Readers {
  Future<void> chooseFiles({String into = ''}) async => openFiles(await _choose(), into: into);

  /// Adds files to the library and opens each in a tab. Those without a group go [into]
  /// this one.
  Future<void> openFiles(List<PickedFile> files, {String into = ''}) async {
    for (final file in files) {
      final name = fileName(file.path);
      final bookmark = file.bookmark;
      final access = bookmark == null ? null : await Native.resolve(bookmark);
      if (access == null) {
        say('$name cannot be read.');
        continue;
      }
      try {
        final book = await _db.add(path: access.path, bookmark: bookmark!);
        final entry = _adopt(book);
        await _placeNew(entry, into);
        await openBook(entry);
      } catch (e) {
        _showBroken(access.path, messageOf(e));
      } finally {
        await Native.release(access.path);
      }
    }
    unawaited(_makeCovers());
  }

  /// Gives a file that is no book a tab with the reason. It does not come into the library.
  void _showBroken(String path, String message) {
    final book = Book(
      id: _brokenId--,
      title: fileName(path),
      author: '',
      format: '',
      path: path,
      cover: Cover.absent,
      chapter: 0,
      offset: 0,
      progress: 0,
      zoom: 1,
      spread: Spread.unset,
      coverAlone: true,
      scroll: false,
      panX: 0,
      panY: 0,
      jumps: '',
      coverColor: 0,
      crop: false,
      reflow: false,
      folder: '',
    );
    final tab = BookTab(Entry(book))..error = message;
    tabs.add(tab);
    select(tab);
  }

  int _brokenId = -1;

  /// Tries again with a password, which is used once and not kept.
  void unlock(BookTab tab, String password) => _openReader(tab, password: password);

  /// Puts a book first in the gallery, new or known.
  Entry _adopt(Book book) {
    final known = entries.where((e) => e.id == book.id).firstOrNull;
    final entry = known ?? Entry(book);
    entry
      ..path = book.path
      ..isMissing = false;
    hidden.removeWhere((e) => e.id == entry.id);
    entries
      ..remove(entry)
      ..insert(0, entry);
    return entry;
  }

  /// Shows a book, in a tab it already has if there is one.
  Future<void> openBook(Entry entry) async {
    final known = tabs.where((t) => t.entry == entry);
    var tab = visible.where((t) => t.entry == entry).firstOrNull ?? known.firstOrNull;
    if (tab == null) {
      if (!await _isThere(entry)) return;
      // A new tab always goes to the left side.
      tab = BookTab(entry);
      tabs.add(tab);
      _saveTabs();
    }
    _touch(entry);
    select(tab);
    await _openReader(tab);
  }

  /// Shows a book beside the one that is open, or was open last.
  Future<void> openBeside(Entry entry) async {
    final current = active ?? sides.front(tabs, isRight: sides.isRightLast) ?? tabs.lastOrNull;
    if (current == null) return openBook(entry);
    if (current.entry == entry) return openCopy(current);
    final known = tabs.where((t) => t.entry == entry);
    var tab =
        known.where((t) => t.isRight != current.isRight).firstOrNull ?? known.firstOrNull;
    if (tab == null) {
      if (!await _isThere(entry)) return;
      tab = BookTab(entry);
      tabs.add(tab);
    }
    _touch(entry);
    // The one it goes beside stays on screen.
    sides.show(current);
    tab.isRight = !current.isRight;
    _saveTabs();
    select(tab);
    await _openReader(tab);
  }

  /// A second view of the same book on the other half, to read at two places.
  Future<void> openCopy(BookTab from) async {
    if (from.entry.id < 0) return;
    final tab = BookTab(from.entry)
      ..isRight = !from.isRight
      ..own = from.own ?? from.entry.place
      ..ownLook = from.ownLook ?? from.entry.look;
    sides.show(from);
    // After the view it copies, which keeps being the one that holds the book's place.
    tabs.insert(tabs.indexOf(from) + 1, tab);
    select(tab);
    _saveTabs();
    await _openReader(tab);
  }

  Future<bool> _isThere(Entry entry) async {
    if (!entry.isMissing || await _find(entry)) return true;
    lost = entry;
    notifyListeners();
    return false;
  }

  void _touch(Entry entry) {
    entries
      ..remove(entry)
      ..insert(0, entry);
    unawaited(_db.touch(id: entry.id));
  }
}
