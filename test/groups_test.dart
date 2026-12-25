import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:landofbooks/app/books_folder.dart';
import 'package:landofbooks/app/groups.dart';

void main() {
  late Directory root;

  setUp(() async => root = await Directory.systemTemp.createTemp('landofbooks-folders-'));
  tearDown(() => root.delete(recursive: true));

  Future<void> file(String path) async {
    await File('${root.path}/$path').create(recursive: true);
  }

  test('a group is a path of names', () {
    expect(nameOfGroup('a/b/c'), 'c');
    expect(parentOfGroup('a/b/c'), 'a/b');
    expect(parentOfGroup('a'), '');
    expect(childGroup('', 'a'), 'a');
    expect(childGroup('a', 'b'), 'a/b');
    expect(isInGroup('a/b', 'a'), isTrue);
    expect(isInGroup('ab', 'a'), isFalse);
    expect(isInGroup('a', ''), isTrue);
    expect(groupLabel('a/b'), 'a / b');
  });

  test('a moved group takes what is below it along', () {
    expect(movedGroup('a/b', 'a', 'x'), 'x/b');
    expect(movedGroup('a', 'a', 'x'), 'x');
    expect(movedGroup('a/b/c', 'a/b', 'x/y'), 'x/y/c');
    expect(movedGroup('a/b/c', 'a', ''), 'b/c');
    expect(movedGroup('a', 'a', ''), '');
  });

  test('a name must be good for a folder on every system', () {
    for (final bad in ['', 'a/b', r'a\b', 'a:b', 'a?', '.hidden', 'end.', 'CON', 'lpt1.txt']) {
      expect(groupNameProblem(bad, '', const []), isNotNull, reason: bad);
    }
    expect(groupNameProblem('Sci-Fi & more', '', const []), isNull);
    expect(groupNameProblem('Фантастика', '', const []), isNull);
    expect(groupNameProblem('poetry', '', const ['Poetry']), isNotNull);
    expect(groupNameProblem('x', 'a/b/c/d/e/f/g/h', const []), isNotNull);
  });

  test('the group of a file is its folder below the books folder', () {
    expect(groupOnDisk('/books/a.txt', '/books'), '');
    expect(groupOnDisk('/books/x/y/a.txt', '/books'), 'x/y');
    expect(groupOnDisk('/books2/a.txt', '/books'), isNull);
    expect(groupOnDisk('/elsewhere/a.txt', '/books'), isNull);
    expect(folderOfGroup('/books/', 'x/y'), '/books/x/y');
    expect(folderOfGroup('/books', ''), '/books');
  }, skip: Platform.isWindows);

  test('folders with books or with nothing are groups', () async {
    await file('a.epub');
    await file('one/b.fb2.zip');
    await file('one/two/c.pdf');
    await file('pictures/photo.jpg');
    await file('.hidden/d.epub');
    await Directory('${root.path}/empty').create();
    await file('only-junk/.DS_Store');
    final found = await lookThrough(root.path);
    String relative(String p) => p.substring(root.path.length + 1).replaceAll(Platform.pathSeparator, '/');
    expect(found.books.map(relative), [
      'a.epub',
      'one/b.fb2.zip',
      'one/two/c.pdf',
    ]);
    expect(found.groups, ['empty', 'one', 'one/two', 'only-junk']);
  });

  test('a free path never names a file that is there', () async {
    await file('a.fb2.zip');
    await file('a (2).fb2.zip');
    await file('.hidden');
    String end(String path) => path.substring(root.path.length + 1);
    expect(end(await freePath(root.path, 'b.txt')), 'b.txt');
    expect(end(await freePath(root.path, 'a.fb2.zip')), 'a (3).fb2.zip');
    expect(end(await freePath(root.path, '.hidden')), '.hidden (2)');
  });

  test('only folders with nothing in them are removed', () async {
    await file('keep/a.txt');
    await file('gone/.DS_Store');
    await Directory('${root.path}/gone/deeper').create();
    await removeEmptyFolders(root.path);
    expect(Directory('${root.path}/gone').existsSync(), isFalse);
    expect(File('${root.path}/keep/a.txt').existsSync(), isTrue);
    expect(root.existsSync(), isTrue);
  });
}
