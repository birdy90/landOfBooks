part of '../app_model.dart';

/// Books that are hidden or whose files are gone.
mixin _Library on _Model, _Settings, _Covers, _Books {
  bool _isBusy = false;

  /// Bookmarks of the folders the user allowed files to be moved out of.
  final _trashFolders = <Uint8List>[];

  void _keepGrant(Uint8List grant) {
    _trashFolders.add(grant);
    _db.setSetting(key: 'trashFolders', value: _trashFolders.map(base64Encode).join(','));
  }

  List<Entry> get hiddenFound => [
    for (final e in hidden)
      if (!e.isMissing) e,
  ];

  /// In the gallery or not, these have no file any more.
  List<Entry> get missing => [
    for (final e in [...entries, ...hidden])
      if (e.isMissing) e,
  ];

  Future<void> refreshHidden() async {
    final books = await _db.hidden();
    final found = <Entry>[];
    for (final book in books) {
      final entry = hidden.where((e) => e.id == book.id).firstOrNull ?? Entry(book);
      await _find(entry);
      found.add(entry);
    }
    hidden
      ..clear()
      ..addAll(found);
    notifyListeners();
    unawaited(_makeCovers());
  }

  Future<void> showHidden() async {
    isManaging = true;
    notifyListeners();
    await checkFiles();
    await refreshHidden();
  }

  void hideHidden() {
    isManaging = false;
    notifyListeners();
  }

  Future<void> restore(List<Entry> books) async {
    // The last comes first, so that their order stays.
    for (final e in books.reversed) {
      await _db.touch(id: e.id);
      _adopt(e.book).isMissing = false;
      hidden.remove(e);
    }
    // _adopt made new entries for them.
    notifyListeners();
    unawaited(_makeCovers());
  }

  /// Deletes what the library knows about books. Their files are not touched.
  Future<void> forget(List<Entry> books) async {
    for (final e in books) {
      _closeAll(e);
      entries.remove(e);
      hidden.remove(e);
      await _db.forget(id: e.id);
      final cover = File(coverPath(e));
      if (cover.existsSync()) await cover.delete();
    }
    notifyListeners();
  }

  /// Moves the files to the Trash, and forgets those that went there.
  Future<void> trash(List<Entry> books) async {
    if (_isBusy) return;
    _isBusy = true;
    var failed = 0;
    var reason = '';
    try {
      for (final e in books) {
        final result = await Native.trash(await _db.bookmark(id: e.id), _trashFolders);
        if (result.grant case final grant?) _keepGrant(grant);
        if (result.status == 'cancelled') break;
        if (result.status == 'done') {
          await forget([e]);
        } else {
          failed++;
          reason = '“${e.title}” was not moved to the Trash. ${result.reason}';
          // Asking again for the same would not help.
          if (result.grant != null) break;
        }
      }
    } finally {
      _isBusy = false;
    }
    if (failed > 0) say(reason);
  }

  /// Lets the user point at the file of a missing book, which brings it back.
  Future<void> findMissing(Entry entry) async {
    final file = (await _choose(multiple: false)).firstOrNull;
    if (file != null) await findAt(entry, file);
  }

  Future<void> findAt(Entry entry, PickedFile file) async {
    final bookmark = file.bookmark;
    final access = bookmark == null ? null : await Native.resolve(bookmark);
    if (access == null) return say('This file cannot be read.');
    final path = access.path;
    try {
      if (await _db.locate(id: entry.id, path: path, bookmark: bookmark!)) {
        await _bringBack(entry, path);
      } else {
        ask((
          title: 'This is not the same file',
          text:
              '${fileName(path)} differs from the file of “${entry.title}”. '
              'Progress, bookmarks and notes may point at other places in it.',
          action: 'Use This File',
          run: () => unawaited(_replace(entry, file)),
        ));
      }
    } catch (e) {
      say(messageOf(e));
    } finally {
      await Native.release(path);
    }
  }

  Future<void> _replace(Entry entry, PickedFile file) async {
    final access = await Native.resolve(file.bookmark!);
    if (access == null) return say('This file cannot be read.');
    try {
      await _db.replace(id: entry.id, path: access.path, bookmark: file.bookmark!);
      await _bringBack(entry, access.path);
    } catch (e) {
      say(messageOf(e));
    } finally {
      await Native.release(access.path);
    }
  }

  Future<void> _bringBack(Entry entry, String path) async {
    final wasHidden = hidden.remove(entry);
    entry
      ..path = path
      ..isMissing = false;
    // A new picture: the file may look different.
    if (entry.cover != Cover.chosen) entry.cover = Cover.notMade;
    if (wasHidden) {
      await _db.touch(id: entry.id);
      entries.insert(0, entry);
    }
    say('“${entry.title}” is in the gallery again');
    unawaited(_makeCovers());
    // The new file may be in the books folder.
    unawaited(scanFolder());
  }

  /// Lets the user point at the file of a missing book.
  Future<void> locate(Entry entry) async {
    lost = null;
    notifyListeners();
    final file = (await _choose(multiple: false)).firstOrNull;
    if (file != null) await locateAt(entry, file);
  }

  Future<void> locateAt(Entry entry, PickedFile file) async {
    final bookmark = file.bookmark;
    final access = bookmark == null ? null : await Native.resolve(bookmark);
    if (access == null) return say('This file cannot be read.');
    try {
      if (await _db.locate(id: entry.id, path: access.path, bookmark: bookmark!)) {
        entry
          ..isMissing = false
          ..path = access.path;
        await openBook(entry);
      } else {
        say('That is a different file. Use Open to add it as a new book.');
      }
    } catch (e) {
      say(messageOf(e));
    } finally {
      await Native.release(access.path);
    }
  }

  /// Takes a book out of the gallery. The file stays where it is.
  Future<void> remove(Entry entry) async {
    lost = null;
    editing = null;
    _closeAll(entry);
    entries.remove(entry);
    // The cover stays for the page of hidden books.
    hidden.insert(0, entry);
    notifyListeners();
    await _db.remove(id: entry.id);
  }
}
