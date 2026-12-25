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
    _keepFolder(base64Encode(bookmark));
    await _watchFolder();
  }

  void removeBooksFolder() {
    _keepFolder('');
    booksFolder = null;
    unawaited(Native.unwatchFolder());
    notifyListeners();
  }

  void _keepFolder(String mark) {
    _folderMark = mark;
    _db.setSetting(key: 'booksFolder', value: mark);
  }

  Future<void> _watchFolder() async {
    if (!hasBooksFolder) return;
    final folder = await Native.watchFolder(base64Decode(_folderMark));
    booksFolder = folder?.path;
    if (folder?.bookmark case final fresh?) _keepFolder(base64Encode(fresh));
    notifyListeners();
    await scanFolder();
  }

  bool _isScanning = false, _scansAgain = false;

  /// Files that are no books, with the time they had, so that they are not read again.
  final _refused = <String, DateTime>{};

  /// Adds the books of the folder that the library does not have. None is opened.
  Future<void> scanFolder() async {
    if (_isScanning) {
      _scansAgain = true;
      return;
    }
    _isScanning = true;
    try {
      do {
        _scansAgain = false;
        final folder = booksFolder;
        if (folder == null) break;
        final known = {for (final e in entries) e.path};
        for (final path in await findBooks(folder)) {
          if (known.contains(path)) continue;
          DateTime? changed;
          try {
            changed = (await File(path).stat()).modified;
            if (_refused[path] == changed) continue;
            final bookmark = (await Native.describe(path))?.bookmark;
            if (bookmark == null) continue;
            final book = await _db.import_(path: path, bookmark: bookmark);
            // The folder may have been taken away meanwhile.
            if (booksFolder != folder) break;
            if (book == null) continue;
            entries.insert(0, Entry(book));
            notifyListeners();
          } catch (e) {
            // Perhaps still being copied: it is tried again once it has changed.
            if (changed != null) _refused[path] = changed;
            debugPrint('$path: ${messageOf(e)}');
          }
        }
        unawaited(_makeCovers());
      } while (_scansAgain);
    } finally {
      _isScanning = false;
    }
  }
}
