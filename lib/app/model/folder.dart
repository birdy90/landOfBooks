part of '../app_model.dart';

/// The folder whose books are added by themselves.
mixin _Folder on _Model, _Covers {
  /// Its bookmark, as base64; empty without one.
  String _folderMark = '';

  /// Where it is now; null without one, or when it is gone.
  String? booksFolder;
  bool get hasBooksFolder => _folderMark.isNotEmpty;

  Future<void> chooseBooksFolder() async {
    final picked = await Native.chooseFolder();
    final bookmark = picked?.bookmark;
    if (bookmark != null) await useBooksFolder(bookmark);
  }

  Future<void> useBooksFolder(Uint8List bookmark) async {
    _stopMirroring();
    _keepFolder(base64Encode(bookmark));
    await _watchFolder();
  }

  void removeBooksFolder() {
    _stopMirroring();
    _keepFolder('');
    booksFolder = null;
    unawaited(Native.unwatchFolder());
    notifyListeners();
  }

  /// Another folder is matched only when asked for, since that may move files.
  void _stopMirroring();

  void _keepFolder(String mark) {
    _folderMark = mark;
    _db.setSetting(key: 'booksFolder', value: mark);
  }

  /// Finds the folder anew, watches it and looks through it. A change can be missed
  /// while the app is away, and a folder can be moved or come back.
  Future<void> _watchFolder() async {
    if (!hasBooksFolder) return;
    // In turn: files that are being moved need the access that this gives anew.
    await _inTurn(() async {
      final mark = _folderMark;
      if (mark.isEmpty) return;
      final folder = await Native.watchFolder(base64Decode(mark));
      // It may have been taken away, or another one chosen, meanwhile.
      if (mark != _folderMark) return;
      booksFolder = folder?.path;
      if (folder?.bookmark case final fresh?) _keepFolder(base64Encode(fresh));
      notifyListeners();
    });
    await scanFolder();
  }

  Future<void>? _scan;
  bool _scansAgain = false;

  /// Files that are no books, with the time they had, so that they are not read again.
  final _refused = <String, DateTime>{};

  /// Adds the books of the folder that the library does not have. None is opened.
  @override
  Future<void> scanFolder() {
    if (_scan case final running?) {
      _scansAgain = true;
      return running;
    }
    return _scan = _scanAll().whenComplete(() => _scan = null);
  }

  Future<void> _scanAll() async {
    do {
      _scansAgain = false;
      await _inTurn(_scanOnce);
    } while (_scansAgain);
  }

  Future<void> _scanOnce() async {
    final folder = booksFolder;
    // A folder that is not there says nothing about its books or groups.
    if (folder == null || !await Directory(folder).exists()) return;
    final found = await lookThrough(folder);
    final known = {for (final e in [...entries, ...hidden]) e.path};
    for (final path in found.books) {
      if (known.contains(path)) continue;
      DateTime? changed;
      try {
        changed = (await File(path).stat()).modified;
        if (_refused[path] == changed) continue;
        final bookmark = (await Native.describe(path))?.bookmark;
        if (bookmark == null) continue;
        final book = await _db.import_(path: path, bookmark: bookmark);
        // The folder may have been taken away meanwhile.
        if (booksFolder != folder) return;
        if (book == null) {
          // A second copy is read once, not at every change.
          if (!await _relink(path, bookmark)) _refused[path] = changed;
          continue;
        }
        entries.insert(0, Entry(book));
        notifyListeners();
      } catch (e) {
        // Perhaps still being copied: it is tried again once it has changed.
        if (changed != null) _refused[path] = changed;
        debugPrint('$path: ${messageOf(e)}');
      }
    }
    await _matchDisk(found.books, found.groups);
    unawaited(_makeCovers());
  }

  /// A file that is a book of the library already: the book goes with it if its own file
  /// is gone, or was moved here. False when the book is somewhere else.
  Future<bool> _relink(String path, Uint8List bookmark) async {
    final id = await _db.bookOf(path: path);
    final entry = [...entries, ...hidden].where((e) => e.id == id).firstOrNull;
    if (entry == null) return false;
    // A bookmark may have followed the file.
    if (await _find(entry)) return entry.path == path;
    await _db.setFile(id: entry.id, path: path, bookmark: bookmark);
    entry
      ..path = path
      ..isMissing = false;
    notifyListeners();
    return true;
  }
}
