import 'dart:io';

import '../ui/platform.dart';

/// What looks like a book by its name. An archive counts only when it says what is in it.
final _book = RegExp(r'\.(pdf|epub|fb2|fb2\.zip|djvu|djv|mobi|azw3|azw|cbz|cbr|txt|rtf|doc)$', caseSensitive: false);

/// The books in a folder and the folders below it. Hidden ones are left out.
Future<List<String>> findBooks(String folder) async {
  final found = <String>[];
  Future<void> look(Directory dir, int depth) async {
    try {
      await for (final e in dir.list(followLinks: false)) {
        final name = fileName(e.path);
        if (name.startsWith('.')) continue;
        if (e is File && _book.hasMatch(name)) found.add(e.path);
        if (e is Directory && depth < 8) await look(e, depth + 1);
      }
    } on FileSystemException {
      // A folder that cannot be read has nothing to offer.
    }
  }

  await look(Directory(folder), 0);
  return found..sort();
}
