import 'dart:io';

import '../ui/platform.dart';

/// What looks like a book by its name. An archive counts only when it says what is in it.
final _book = RegExp(r'\.(pdf|epub|fb2|fb2\.zip|djvu|djv|mobi|azw3|azw|cbz|cbr|txt|rtf|doc)$', caseSensitive: false);

/// What systems leave in folders by themselves. A folder with only this is empty.
final _junk = RegExp(r'^(\..*|thumbs\.db|desktop\.ini)$', caseSensitive: false);

/// The deepest folder below the books folder that is looked into.
const deepestFolder = 8;

/// The books in a folder and the folders below it, and those folders as groups: names with
/// `/` between them. A folder counts as a group when it has a book in it, or nothing at
/// all. Hidden ones are left out.
Future<({List<String> books, List<String> groups})> lookThrough(String folder) async {
  final books = <String>[], groups = <String>[];

  /// Whether the folder has a book in it or below, or is empty.
  Future<bool> look(Directory dir, String group, int depth) async {
    var hasBook = false, isEmpty = true;
    try {
      await for (final e in dir.list(followLinks: false)) {
        final name = fileName(e.path);
        if (!_junk.hasMatch(name)) isEmpty = false;
        if (name.startsWith('.')) continue;
        if (e is File && _book.hasMatch(name)) {
          books.add(e.path);
          hasBook = true;
        }
        if (e is Directory && depth < deepestFolder) {
          final below = group.isEmpty ? name : '$group/$name';
          if (await look(e, below, depth + 1)) {
            groups.add(below);
            hasBook = true;
          }
        }
      }
    } on FileSystemException {
      // A folder that cannot be read has nothing to offer.
      return false;
    }
    return hasBook || isEmpty;
  }

  await look(Directory(folder), '', 0);
  return (books: books..sort(), groups: groups..sort());
}

/// The books in a folder and the folders below it.
Future<List<String>> findBooks(String folder) async => (await lookThrough(folder)).books;

/// The group that the place of a file in [folder] stands for: empty right in the folder,
/// null outside of it.
String? groupOnDisk(String path, String folder) {
  final separator = Platform.pathSeparator;
  final root = folder.endsWith(separator) ? folder : '$folder$separator';
  if (!path.startsWith(root)) return null;
  final parts = path.substring(root.length).split(separator)..removeLast();
  return parts.join('/');
}

/// Where the folder of a group is.
String folderOfGroup(String folder, String group) {
  final separator = Platform.pathSeparator;
  final root = folder.endsWith(separator) ? folder.substring(0, folder.length - 1) : folder;
  return group.isEmpty ? root : '$root$separator${group.split('/').join(separator)}';
}

/// A path for a file of [name] in [folder] where nothing is yet: `Name (2).epub` and so on.
Future<String> freePath(String folder, String name) async {
  final separator = Platform.pathSeparator;
  // `.fb2.zip` stays in one piece.
  final end = RegExp(r'(\.fb2\.zip|\.[^.]*)$', caseSensitive: false).firstMatch(name);
  final at = end == null || end.start == 0 ? name.length : end.start;
  var path = '$folder$separator$name';
  for (var n = 2; await FileSystemEntity.type(path, followLinks: false) != FileSystemEntityType.notFound; n++) {
    path = '$folder$separator${name.substring(0, at)} ($n)${name.substring(at)}';
  }
  return path;
}

/// [group] as the folders that are there already write it. A disk that does not tell
/// upper from lower case would take `Music` for the folder `music`, and list the latter.
Future<String> groupAsOnDisk(String folder, String group) async {
  var found = '';
  for (final name in group.split('/')) {
    var written = name;
    try {
      await for (final e in Directory(folderOfGroup(folder, found)).list(followLinks: false)) {
        final other = fileName(e.path);
        if (e is! Directory || other.toLowerCase() != name.toLowerCase()) continue;
        written = other;
        if (other == name) break;
      }
    } on FileSystemException {
      // Not there yet.
    }
    found = found.isEmpty ? written : '$found/$written';
  }
  return found;
}

/// Removes the folders below [folder] that have nothing in them, and [folder] itself too
/// if [isItself].
Future<void> removeEmptyFolders(String folder, {bool isItself = false}) async {
  Future<void> look(Directory dir, bool isRemoved, int depth) async {
    try {
      final inside = await dir.list(followLinks: false).toList();
      for (final e in inside) {
        if (e is Directory && depth < deepestFolder && !fileName(e.path).startsWith('.')) {
          await look(e, true, depth + 1);
        }
      }
      if (!isRemoved) return;
      final left = await dir.list(followLinks: false).toList();
      if (left.any((e) => e is! File || !_junk.hasMatch(fileName(e.path)))) return;
      await dir.delete(recursive: true);
    } on FileSystemException {
      // It stays.
    }
  }

  await look(Directory(folder), isItself, 0);
}
