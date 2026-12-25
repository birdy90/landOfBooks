part of '../app_model.dart';

/// Groups of books, and the files of the books folder that may follow them.
///
/// A group is only a word in the library, until [isMirroring]: then the groups and the
/// folders below the books folder are the same for the files that are in it. A file from
/// elsewhere is never moved by grouping.
mixin _Groups on _Model, _Settings, _Tabs, _Readers, _Library, _Folder {
  /// The user wants folders and groups to match.
  bool mirrorsFolders = false;

  bool get isMirroring => mirrorsFolders && booksFolder != null;

  @override
  void _stopMirroring() {
    if (mirrorsFolders) _keepMirroring(false);
  }

  /// The groups right below [parent], by name.
  List<String> groupsIn(String parent) => [
    for (final g in groups)
      if (parentOfGroup(g) == parent) g,
  ]..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

  List<String> get allGroups =>
      groups.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

  /// Shows a group in the gallery; empty is the top.
  void openShelf(String group) {
    shelf = group;
    notifyListeners();
  }

  /// The top of the gallery, from anywhere.
  void goHome() {
    if (shelf.isNotEmpty) openShelf('');
    select(null);
  }

  @override
  Future<void> _placeNew(Entry entry, String into) async {
    final folder = booksFolder;
    final disk = isMirroring ? groupOnDisk(entry.path, folder!) : null;
    final group = disk ?? (entry.folder.isEmpty ? into : entry.folder);
    if (group != entry.folder) await _setGroup(entry, group);
  }

  Future<void> _setGroup(Entry entry, String group) async {
    await _db.setFolder(id: entry.id, path: group);
    entry.folder = group;
    _listGroup(group);
  }

  void _listGroup(String group) {
    for (var g = group; g.isNotEmpty; g = parentOfGroup(g)) {
      groups.add(g);
    }
  }

  /// False, with the reason on screen, when the name will not do.
  Future<bool> createGroup(String name, {String parent = ''}) async {
    name = name.trim();
    final problem = groupNameProblem(name, parent, groups);
    if (problem != null) {
      say(problem);
      return false;
    }
    final group = childGroup(parent, name);
    return _inTurn(() async {
      if (isMirroring) {
        if (!await _allowWriting()) return false;
        try {
          await Directory(folderOfGroup(booksFolder!, group)).create(recursive: true);
        } on FileSystemException catch (e) {
          say('The folder was not made. ${e.osError?.message ?? e.message}');
          return false;
        }
      }
      await _db.addFolder(path: group);
      _listGroup(group);
      notifyListeners();
      return true;
    });
  }

  Future<void> moveToGroup(List<Entry> books, String group) async {
    if (!isMirroring) {
      for (final e in books) {
        await _setGroup(e, group);
      }
      notifyListeners();
      return;
    }
    await _onDisk(() async {
      final files = <Entry, String>{};
      for (final e in books) {
        if (groupOnDisk(e.path, booksFolder!) != null && !e.isMissing) {
          files[e] = group;
        } else {
          await _setGroup(e, group);
        }
      }
      _tell(await _moveFiles(files, regroups: true));
    });
  }

  Future<void> renameGroup(String group, String name) async {
    name = name.trim();
    if (name == nameOfGroup(group)) return;
    final parent = parentOfGroup(group);
    final problem = groupNameProblem(name, parent, [...groups]..remove(group));
    if (problem != null) return say(problem);
    await _relocate(group, childGroup(parent, name));
  }

  /// Puts a group with all in it below another one.
  Future<void> moveGroup(String group, String parent) async {
    if (parent == parentOfGroup(group) || isInGroup(parent, group) && parent.isNotEmpty) return;
    final problem = groupNameProblem(nameOfGroup(group), parent, groups);
    if (problem != null) return say(problem);
    await _relocate(group, childGroup(parent, nameOfGroup(group)));
  }

  /// What is in the group goes one level up.
  Future<void> deleteGroup(String group) => _relocate(group, parentOfGroup(group));

  Future<void> _relocate(String from, String to) async {
    if (!isMirroring) {
      await _inTurn(() => _relist(from, to));
      return;
    }
    await _onDisk(() async {
      final folder = booksFolder!;
      final source = folderOfGroup(folder, from), target = folderOfGroup(folder, to);
      final inside = [
        for (final e in [...entries, ...hidden])
          if (isInGroup(e.folder, from) && e.path.startsWith('$source${Platform.pathSeparator}')) e,
      ];
      final isCaseOnly = from.toLowerCase() == to.toLowerCase();
      final isFree =
          isCaseOnly ||
          to.isNotEmpty &&
              await FileSystemEntity.type(target, followLinks: false) ==
                  FileSystemEntityType.notFound;
      if (isFree && await Directory(source).exists()) {
        // The folder moves as a whole, with whatever else is in it.
        var isDone = false;
        await _closed(inside, () async {
          try {
            var dir = Directory(source);
            // A disk that does not tell upper from lower case needs a step between.
            if (isCaseOnly) dir = await dir.rename('$source.renaming');
            await Directory(folderOfGroup(folder, parentOfGroup(to))).create(recursive: true);
            await dir.rename(target);
            isDone = true;
          } on FileSystemException catch (e) {
            say('The folder was not renamed. ${e.osError?.message ?? e.message}');
          }
          if (!isDone) return;
          for (final e in inside) {
            await _setPath(e, '$target${e.path.substring(source.length)}');
          }
        });
        if (isDone) await _relist(from, to);
        return;
      }
      // Into a folder that is there already: file by file. The library goes first, so
      // that each book knows its new group; a file that stays behind takes its book back
      // at the next scan.
      for (final g in [...groups]) {
        if (isInGroup(g, from) && g != from) {
          await Directory(folderOfGroup(folder, movedGroup(g, from, to))).create(recursive: true);
        }
      }
      await _relist(from, to);
      _tell(await _moveFiles({for (final e in inside) if (!e.isMissing) e: e.folder}));
      await removeEmptyFolders(source, isItself: true);
    });
  }

  /// In the library alone.
  Future<void> _relist(String from, String to) async {
    await _db.moveFolder(from: from, to: to);
    for (final e in [...entries, ...hidden]) {
      if (isInGroup(e.folder, from)) e.folder = movedGroup(e.folder, from, to);
    }
    groups
      ..clear()
      ..addAll(await _db.folders());
    if (isInGroup(shelf, from) && shelf.isNotEmpty) shelf = movedGroup(shelf, from, to);
    notifyListeners();
  }

  /// Ends all grouping. Files stay where they are.
  Future<void> resetGroups() => _inTurn(() async {
    _keepMirroring(false);
    await _db.resetFolders();
    groups.clear();
    shelf = '';
    for (final e in [...entries, ...hidden]) {
      e.folder = '';
    }
    notifyListeners();
  });

  void _keepMirroring(bool to) {
    mirrorsFolders = to;
    _db.setSetting(key: 'mirrorFolders', value: to ? '1' : '0');
  }

  /// The books whose files would move into subfolders if folders were matched now.
  Map<Entry, String> get booksToArrange {
    final folder = booksFolder;
    if (folder == null) return const {};
    return {
      for (final e in entries)
        if (!e.isMissing && e.folder.isNotEmpty)
          if (groupOnDisk(e.path, folder) case final disk? when disk != e.folder) e: e.folder,
    };
  }

  /// Turning it on moves the files of the books folder into the folders of their groups.
  /// Where a book has no group, the folder it is in becomes one.
  Future<void> setMirroring(bool to) async {
    if (!to) {
      _keepMirroring(false);
      notifyListeners();
      return;
    }
    if (booksFolder == null) return;
    await _onDisk(() async {
      final folder = booksFolder!;
      // Once matched, the disk decides. So matching begins only when every group has its
      // folder and every file is in it: else a group would be lost to what is on disk.
      for (final g in allGroups) {
        try {
          await Directory(folderOfGroup(folder, g)).create(recursive: true);
        } on FileSystemException catch (e) {
          say('No folder was made for “${groupLabel(g)}”. ${e.osError?.message ?? e.message}');
          return;
        }
      }
      // Deepest first, so that each is renamed while it still has the name listed here.
      for (final g in allGroups.reversed) {
        final written = await groupAsOnDisk(folder, g);
        if (written != g) await _relist(g, written);
      }
      final result = await _moveFiles(booksToArrange, regroups: true);
      _tell(result);
      if (result.failed == 0 && !result.isCancelled) _keepMirroring(true);
    });
  }

  /// The books with a file that is not in the books folder.
  List<Entry> get booksOutside {
    final folder = booksFolder;
    if (folder == null) return const [];
    return [
      for (final e in entries)
        if (e.id > 0 && !e.isMissing && groupOnDisk(e.path, folder) == null) e,
    ];
  }

  /// Moves the files of all books into the books folder.
  Future<void> gatherBooks() async {
    if (booksFolder == null) return;
    await _onDisk(() async {
      final result = await _moveFiles({
        for (final e in booksOutside) e: isMirroring ? e.folder : '',
      });
      _tell(result, done: (n) => n == 1 ? '1 file was moved.' : '$n files were moved.');
    });
  }

  /// Moves every book file of the subfolders to the top of the books folder. Groups stay
  /// as they are, and folders are no longer matched with them.
  Future<void> flattenFolders() async {
    if (booksFolder == null) return;
    await _onDisk(() async {
      _keepMirroring(false);
      final folder = booksFolder!;
      final known = {
        for (final e in [...entries, ...hidden]) e.path: e,
      };
      final files = <Entry, String>{}, others = <String>[];
      for (final path in (await lookThrough(folder)).books) {
        if (groupOnDisk(path, folder) == '') continue;
        if (known[path] case final entry?) {
          files[entry] = '';
        } else {
          others.add(path);
        }
      }
      final result = await _moveFiles(files);
      var (moved, failed, reason) = (result.moved, result.failed, result.reason);
      if (!result.isCancelled) {
        // Files that are no books of the library, such as second copies.
        for (final path in others) {
          final bookmark = (await Native.describe(path))?.bookmark;
          if (bookmark == null) continue;
          final to = await freePath(folderOfGroup(folder, ''), fileName(path));
          final one = await _move(bookmark, to);
          if (one.status == 'cancelled') break;
          if (one.status == 'done') {
            moved++;
          } else {
            failed++;
            reason = one.reason;
          }
        }
      }
      await removeEmptyFolders(folder);
      _tell(
        (moved: moved, failed: failed, reason: reason, isCancelled: result.isCancelled),
        done: (n) => n == 1 ? '1 file was moved.' : '$n files were moved.',
      );
    });
  }

  /// One piece of work on the files at a time, with no scan of the folder in the middle.
  /// Whether folders can be made in the books folder; the reason is on screen if not.
  Future<bool> _allowWriting() async {
    final result = await Native.allowWriting(booksFolder!, _trashFolders);
    if (result.grant case final grant?) _keepGrant(grant);
    if (result.status == 'done') return true;
    if (result.status == 'failed') say(result.reason);
    return false;
  }

  Future<void> _onDisk(Future<void> Function() work) async {
    await _inTurn(() async {
      isMovingFiles = true;
      notifyListeners();
      try {
        // Where the files are now: they may have been moved by hand.
        await checkFiles();
        for (final e in hidden) {
          await _find(e);
        }
        if (await _allowWriting()) await work();
      } finally {
        isMovingFiles = false;
        notifyListeners();
      }
    });
    await scanFolder();
  }

  /// Moves the files of books into the folders of groups. With [regroups] each book gets
  /// that group, once its file is there.
  Future<_Moves> _moveFiles(Map<Entry, String> files, {bool regroups = false}) async {
    var moved = 0, failed = 0, reason = '', isCancelled = false;
    final left = <String>{};
    await _closed([...files.keys], () async {
      for (final MapEntry(key: entry, value: group) in files.entries) {
        final folder = folderOfGroup(booksFolder!, group);
        if (File(entry.path).parent.path == folder) {
          if (regroups) await _setGroup(entry, group);
          continue;
        }
        String to;
        try {
          await Directory(folder).create(recursive: true);
          to = await freePath(folder, fileName(entry.path));
        } on FileSystemException catch (e) {
          failed++;
          reason = e.osError?.message ?? e.message;
          continue;
        }
        final bookmark = await _db.bookmark(id: entry.id);
        final result = await _move(bookmark, to);
        if (result.status == 'cancelled') {
          isCancelled = true;
          break;
        }
        if (result.status != 'done') {
          failed++;
          reason = '“${entry.title}” was not moved. ${result.reason}';
          continue;
        }
        left.add(File(entry.path).parent.path);
        await _setPath(entry, to, bookmark: result.bookmark ?? bookmark);
        if (regroups) await _setGroup(entry, group);
        moved++;
      }
    });
    await _removeLeft(left);
    return (moved: moved, failed: failed, reason: reason, isCancelled: isCancelled);
  }

  /// A subfolder that the app's own move left empty goes, unless it is a group: kept, it
  /// would become one at the next scan.
  Future<void> _removeLeft(Set<String> folders) async {
    for (final path in folders) {
      var folder = path;
      var group = groupOnDisk('$folder${Platform.pathSeparator}.', booksFolder!);
      while (group != null && group.isNotEmpty && !groups.contains(group)) {
        await removeEmptyFolders(folder, isItself: true);
        folder = Directory(folder).parent.path;
        group = parentOfGroup(group);
      }
    }
  }

  Future<({String status, String reason, Uint8List? grant, Uint8List? bookmark})> _move(
    Uint8List bookmark,
    String to,
  ) async {
    final result = await Native.move(bookmark, to, _trashFolders);
    if (result.grant case final grant?) _keepGrant(grant);
    return result;
  }

  Future<void> _setPath(Entry entry, String path, {Uint8List? bookmark}) async {
    bookmark ??= (await Native.describe(path))?.bookmark ?? await _db.bookmark(id: entry.id);
    await _db.setFile(id: entry.id, path: path, bookmark: bookmark);
    entry
      ..path = path
      ..isMissing = false;
  }

  /// Runs [work] with the books closed, since an open file cannot be moved everywhere.
  /// Those on screen open again after it.
  Future<void> _closed(List<Entry> books, Future<void> Function() work) async {
    _moving.addAll(books);
    try {
      for (final tab in [...tabs]) {
        if (!books.contains(tab.entry) || tab.reader == null) continue;
        // The password was not kept, so it is asked for again.
        tab.isLocked = tab._hasPassword;
        // A hidden window draws no frames, and must not hold the move up.
        await _putAway(tab).timeout(const Duration(milliseconds: 500), onTimeout: () {});
      }
      await work();
    } finally {
      _moving.removeAll(books);
      for (final t in visible) {
        unawaited(_openReader(t));
      }
    }
  }

  void _tell(_Moves result, {String Function(int)? done}) {
    if (result.failed == 1) {
      say(result.reason);
    } else if (result.failed > 1) {
      say('${result.failed} files were not moved. ${result.reason}');
    } else if (done != null && !result.isCancelled) {
      say(done(result.moved));
    }
  }

  @override
  Future<void> _matchDisk(List<String> books, List<String> onDisk) async {
    final folder = booksFolder;
    if (!mirrorsFolders || folder == null) return;
    final found = books.toSet();
    final all = [...entries, ...hidden];
    var changed = false;
    for (final e in all) {
      if (!found.contains(e.path)) continue;
      final disk = groupOnDisk(e.path, folder);
      if (disk == null || disk == e.folder) continue;
      await _setGroup(e, disk);
      changed = true;
    }
    for (final g in onDisk) {
      if (groups.contains(g)) continue;
      await _db.addFolder(path: g);
      _listGroup(g);
      changed = true;
    }
    // Groups whose folder is gone go too, unless books from elsewhere are in them. A
    // folder with other files in it is not listed, but keeps its group.
    final there = onDisk.toSet();
    final gone = <String>[];
    for (final g in groups) {
      if (there.contains(g) || all.any((e) => isInGroup(e.folder, g))) continue;
      if (!await Directory(folderOfGroup(folder, g)).exists()) gone.add(g);
    }
    if (gone.isNotEmpty) {
      await _db.dropFolders(paths: gone);
      groups.removeAll(gone);
      changed = true;
    }
    while (shelf.isNotEmpty && !groups.contains(shelf)) {
      shelf = parentOfGroup(shelf);
      changed = true;
    }
    if (changed) notifyListeners();
  }
}

/// How a move of several files went.
typedef _Moves = ({int moved, int failed, String reason, bool isCancelled});
