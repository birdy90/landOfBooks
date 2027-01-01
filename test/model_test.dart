/// The library, the tabs, groups and the files behind them.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:landofbooks/app/app_model.dart';
import 'package:landofbooks/app/group_actions.dart';
import 'package:landofbooks/core/rust/page.dart';
import 'package:landofbooks/reader/paged_reader.dart';

import 'support/app.dart';

void main() {
  late Sandbox box;
  late Timer frames;

  setUp(() async {
    box = await Sandbox.make();
    frames = drawFrames();
  });
  tearDown(() async {
    frames.cancel();
    await box.remove();
  });

  Future<AppModel> appWith(List<String> paths, {bool withFolder = false}) async {
    final app = await box.app(withFolder: withFolder);
    final files = [for (final p in paths) Sandbox.picked(await box.book(p))];
    await app.openFiles(files);
    return app;
  }

  /// A book opens again after its file has moved, but not at once.
  Future<void> opened(AppModel app) async {
    for (var i = 0; i < 500 && app.active!.reader == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  test('a paragraph is found among the words of a page', () {
    Word word(String text, double left, double top) => Word(
      text: text,
      edges: Float32List(0),
      joins: false,
      left: left / 100,
      top: top / 100,
      right: (left + 10) / 100,
      bottom: (top + 2) / 100,
    );
    final words = [
      word('One', 10, 10), word('two', 21, 10), // a line
      word('three.', 10, 13), // the last one of its paragraph
      word('Four', 13, 16), word('five', 24, 16), // indented
      word('six', 10, 19),
      word('Seven', 10, 30), // after a space
    ];
    const page = Size(100, 100);
    expect(paragraphAround(words, 1, page), (0, 2));
    expect(paragraphAround(words, 5, page), (3, 5));
    expect(paragraphAround(words, 6, page), (6, 6));
  });

  test('clicks in a row are counted', () async {
    final app = await box.app();
    Duration at(int ms) => Duration(milliseconds: ms);
    app.countClick(const Offset(10, 10), at(0));
    app.countClick(const Offset(11, 10), at(200));
    app.countClick(const Offset(10, 11), at(400));
    expect(app.clicks, 3);
    app.countClick(const Offset(10, 11), at(1400));
    expect(app.clicks, 1);
    app.countClick(const Offset(90, 11), at(1500));
    expect(app.clicks, 1);
  });

  test('the switch for dragging pages is off, and is kept', () async {
    final app = await box.app();
    expect(app.dragsPages, isFalse);
    app.setDragsPages(true);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect((await box.app()).dragsPages, isTrue);
  });

  group('tabs', () {
    test('a new tab goes to the left, also from the right half', () async {
      final app = await appWith(['away/a.txt', 'away/b.txt']);
      app.moveToSide(app.tabs.last, isRight: true);
      expect(app.active!.isRight, isTrue);
      await app.openFiles([Sandbox.picked(await box.book('away/c.txt'))]);
      expect(app.active!.entry, app.named('c.txt'));
      expect(app.active!.isRight, isFalse);
      expect(app.visible.map((t) => t.isRight), [false, true]);
    });

    test('home shows the top of the gallery', () async {
      final app = await appWith(['away/a.txt']);
      await app.createGroup('Novels');
      app.openShelf('Novels');
      app.goHome();
      expect(app.active, isNull);
      expect(app.shelf, '');
    });

    test('tabs, sides and the split come back after a restart', () async {
      var app = await appWith(['away/a.txt', 'away/b.txt']);
      app.moveToSide(app.tabs.last, isRight: true);
      app.setShare(.6, isKept: true);
      await app.saved();
      app = await box.app();
      expect(app.tabs.map((t) => t.isRight), [false, true]);
      expect(app.sides.share, .6);
    });

    test('a book opens once, and closing its tab leaves it in the library', () async {
      final app = await appWith(['away/a.txt']);
      await app.openBook(app.named('a.txt'));
      expect(app.tabs, hasLength(1));
      app.close(app.tabs.single);
      expect(app.tabs, isEmpty);
      expect(app.entries, hasLength(1));
    });

    test('a file that is no book gets a tab and stays out of the library', () async {
      final app = await box.app();
      await app.openFiles([Sandbox.picked(await box.book('away/a.xyz'))]);
      expect(app.tabs.single.error, isNotNull);
      expect(app.entries, isEmpty);
    });
  });

  group('library', () {
    test('removing, restoring and forgetting a book', () async {
      final app = await appWith(['away/a.txt']);
      final entry = app.named('a.txt');
      await app.remove(entry);
      expect(app.entries, isEmpty);
      expect(app.tabs, isEmpty);
      await app.restore([entry]);
      expect(app.entries, hasLength(1));
      await app.forget([app.entries.single]);
      expect((await box.app()).entries, isEmpty);
      expect(box.has('away/a.txt'), isTrue);
    });

    test('a book whose file is gone is marked, and found again', () async {
      final app = await appWith(['away/a.txt']);
      final entry = app.named('a.txt');
      final moved = await File(entry.path).rename(box.at('away/b.txt'));
      await app.checkFiles();
      expect(entry.isMissing, isTrue);
      expect(app.missing, [entry]);
      await app.findAt(entry, Sandbox.picked(moved.path));
      expect(entry.isMissing, isFalse);
      expect(entry.path, moved.path);
    });

    test('titles, progress and notes stay', () async {
      var app = await appWith(['away/a.txt']);
      final entry = app.named('a.txt');
      app.rename(entry, '  My Title ');
      app.markAsRead(entry);
      await app.saved();
      app = await box.app();
      expect(app.entries.single.title, 'My Title');
      expect(app.entries.single.isFinished, isTrue);
      await app.resetProgress(app.entries.single);
      await app.saved();
      expect((await box.app()).entries.single.isStarted, isFalse);
    });

    test('settings stay', () async {
      var app = await box.app();
      app
        ..setTheme('dark')
        ..setSortByTitle(true)
        ..setShowsFormat(false)
        ..setGrouping(started: false, finished: false)
        ..setOptions(app.options.copyWith(justify: !app.options.justify, margins: 2));
      final justify = app.options.justify;
      await Future<void>.delayed(const Duration(milliseconds: 100));
      app = await box.app();
      expect(app.theme, 'dark');
      expect(app.sortByTitle, isTrue);
      expect(app.showsFormat, isFalse);
      expect(app.startedFirst, isFalse);
      expect(app.finishedLast, isFalse);
      expect(app.options.justify, justify);
      expect(app.options.margins, 2);
    });
  });

  group('books folder', () {
    test('its books are added by themselves', () async {
      await box.book('books/a.txt');
      await box.book('books/deep/b.txt');
      final app = await box.app(withFolder: true);
      expect(app.entries, hasLength(2));
      expect(app.tabs, isEmpty);
      expect(app.groups, isEmpty, reason: 'folders are not matched unless asked');
      await box.book('books/c.txt');
      await app.scanFolder();
      expect(app.entries, hasLength(3));
    });

    test('coming back to the app finds what was missed', () async {
      final app = await box.app(withFolder: true);
      // Gone and back, as a folder that was replaced.
      await Directory(box.books).delete();
      await box.book('books/a.txt');
      expect(app.entries, isEmpty);
      final binding = TestWidgetsFlutterBinding.instance;
      for (final state in [AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        binding.handleAppLifecycleStateChanged(state);
      }
      for (var i = 0; i < 200 && app.entries.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(app.entries, hasLength(1));
    });

    test('a failed check of the files does not stop the folder', () async {
      await box.book('books/a.txt');
      await box.app(withFolder: true);
      await box.book('books/b.txt');
      box.failing.add('resolve');
      final app = await box.app();
      expect(app.entries, hasLength(2));
    });
  });

  group('groups in the library only', () {
    test('books move between groups and no file does', () async {
      var app = await appWith(['away/a.txt', 'books/b.txt'], withFolder: true);
      expect(await app.createGroup('Novels'), isTrue);
      expect(await app.createGroup('novels'), isFalse);
      expect(await app.createGroup('Old', parent: 'Novels'), isTrue);
      await app.moveToGroup([app.named('a.txt'), app.named('b.txt')], 'Novels/Old');
      expect(box.has('away/a.txt') && box.has('books/b.txt'), isTrue);
      expect(box.hasFolder('books/Novels'), isFalse);
      app = await box.app(withFolder: true);
      expect(app.named('a.txt').folder, 'Novels/Old');
      expect(app.groupsIn(''), ['Novels']);
      expect(app.groupsIn('Novels'), ['Novels/Old']);
    });

    test('renaming, moving and deleting a group', () async {
      final app = await appWith(['away/a.txt']);
      await app.createGroup('A');
      await app.createGroup('B');
      await app.moveToGroup([app.named('a.txt')], 'A');
      app.openShelf('A');
      await app.renameGroup('A', 'C');
      expect(app.shelf, 'C');
      expect(app.named('a.txt').folder, 'C');
      await app.moveGroup('C', 'B');
      expect(app.named('a.txt').folder, 'B/C');
      await app.moveGroup('B', 'B/C');
      expect(app.allGroups, ['B', 'B/C']);
      await app.deleteGroup('B/C');
      expect(app.named('a.txt').folder, 'B');
      expect(app.allGroups, ['B']);
    });

    test('reset ends all grouping and leaves the files', () async {
      var app = await appWith(['books/sub/a.txt'], withFolder: true);
      await app.moveToGroup([app.named('a.txt')], 'G');
      await app.resetGroups();
      expect(app.groups, isEmpty);
      expect(app.named('a.txt').folder, '');
      expect(box.has('books/sub/a.txt'), isTrue);
      app = await box.app(withFolder: true);
      expect(app.groups, isEmpty);
    });

    test('the menu of a book puts it into a group', () async {
      final app = await appWith(['away/a.txt']);
      await app.createGroup('Novels');
      box.picks.add('Novels');
      await showMoveToMenu(app, [app.named('a.txt')], Offset.zero);
      expect(box.menu, ['Library', 'Novels', '-', 'New Group…']);
      expect(app.named('a.txt').folder, 'Novels');
    });
  });

  group('matching subfolders', () {
    test('turning it on moves grouped files and groups the others by folder', () async {
      final app = await appWith(['books/a.txt', 'away/out.txt'], withFolder: true);
      await box.book('books/Disk/b.txt');
      await app.openFiles([Sandbox.picked(await box.book('books/Old/c.txt'))]);
      await app.moveToGroup([app.named('c.txt')], 'Novels');
      await Directory(box.at('books/Empty')).create();
      await app.scanFolder();
      final a = app.named('a.txt');
      await app.moveToGroup([a, app.named('out.txt')], 'Novels');
      app.markAsRead(a);
      await app.saved();
      expect(app.booksToArrange.keys, unorderedEquals([a, app.named('c.txt')]));

      askMirroring(app);
      expect(app.question!.title, contains('2 files'));
      expect(box.has('books/a.txt'), isTrue, reason: 'nothing moves before the answer');
      await app.setMirroring(true);

      expect(app.isMirroring, isTrue);
      expect(box.has('books/Novels/a.txt'), isTrue);
      expect(box.has('books/a.txt'), isFalse);
      expect(box.hasFolder('books/Old'), isFalse, reason: 'left empty by the move');
      expect(box.has('away/out.txt'), isTrue, reason: 'a file from elsewhere stays');
      expect(app.named('out.txt').folder, 'Novels');
      expect(app.named('b.txt').folder, 'Disk');
      expect(app.allGroups, isNot(contains('Old')));
      expect(app.allGroups, ['Disk', 'Empty', 'Novels']);
      expect(a.path, box.at('books/Novels/a.txt'));

      final again = await box.app(withFolder: true);
      expect(again.isMirroring, isTrue);
      expect(again.named('a.txt').id, a.id);
      expect(again.named('a.txt').isFinished, isTrue);
      expect(again.named('a.txt').isMissing, isFalse);
    });

    Future<AppModel> matched(List<String> paths) async {
      final app = await appWith(paths, withFolder: true);
      await app.setMirroring(true);
      return app;
    }

    test('turning it on gives every group a folder and loses none', () async {
      final app = await appWith(['books/a.txt', 'away/out.txt'], withFolder: true);
      await box.book('books/Kept/picture.jpg');
      await box.book('books/wien/picture.jpg');
      for (final g in ['Empty', 'Music', 'Kept', 'Wien', 'Outside']) {
        await app.createGroup(g);
      }
      await app.createGroup('Jazz', parent: 'Music');
      await app.createGroup('Modern', parent: 'Music/Jazz');
      await app.moveToGroup([app.named('a.txt')], 'Wien');
      await app.moveToGroup([app.named('out.txt')], 'Outside');

      await app.setMirroring(true);
      await app.scanFolder();

      // A disk that does not tell the cases apart has the folder already, in its own way.
      final wien = Platform.isLinux ? 'Wien' : 'wien';
      expect(app.isMirroring, isTrue);
      for (final g in ['Empty', 'Kept', 'Music', 'Music/Jazz', 'Music/Jazz/Modern', 'Outside', wien]) {
        expect(box.hasFolder('books/$g'), isTrue, reason: g);
        expect(app.allGroups, contains(g));
      }
      expect(app.allGroups, hasLength(7));
      expect(app.named('a.txt').folder, wien);
      expect(box.has('books/$wien/a.txt'), isTrue);
      expect(app.named('out.txt').folder, 'Outside');
      expect((await box.app(withFolder: true)).allGroups, app.allGroups);
    });

    Future<void> staysOff(AppModel app) async {
      await app.setMirroring(true);
      await app.scanFolder();
      expect(app.isMirroring, isFalse);
      expect(app.allGroups, ['Empty', 'Music']);
      expect(app.named('a.txt').folder, 'Music');
      expect(box.has('books/a.txt'), isTrue);
      expect((await box.app(withFolder: true)).named('a.txt').folder, 'Music');
    }

    Future<AppModel> grouped() async {
      final app = await appWith(['books/a.txt'], withFolder: true);
      await app.createGroup('Empty');
      await app.moveToGroup([app.named('a.txt')], 'Music');
      return app;
    }

    test('it stays off when a folder cannot be made', () async {
      final app = await grouped();
      // A file is in the way of the folder.
      await box.book('books/Music');
      await staysOff(app);
      expect(app.notice, contains('Music'));
    });

    test('it stays off when the folder may not be written to', () async {
      final app = await grouped();
      box.refused.add('allowWriting');
      await staysOff(app);
    });

    test('it stays off when a file is not moved', () async {
      final app = await grouped();
      box.refused.add('move');
      await staysOff(app);
    });

    test('grouping moves a file of the folder, never one from elsewhere', () async {
      final app = await matched(['books/a.txt', 'away/b.txt']);
      await app.createGroup('G');
      expect(box.hasFolder('books/G'), isTrue);
      await app.moveToGroup([app.named('a.txt'), app.named('b.txt')], 'G');
      expect(box.has('books/G/a.txt'), isTrue);
      expect(box.has('away/b.txt'), isTrue);
      await app.moveToGroup([app.named('a.txt')], '');
      expect(box.has('books/a.txt'), isTrue);
    });

    test('files of the same name do not write over each other', () async {
      final app = await matched(['books/x/a.txt', 'books/y/a.txt']);
      final [one, two] = app.entries;
      final texts = {for (final e in app.entries) e.id: File(e.path).readAsStringSync()};
      await app.moveToGroup([one, two], 'z');
      expect(box.has('books/z/a.txt'), isTrue);
      expect(box.has('books/z/a (2).txt'), isTrue);
      for (final e in app.entries) {
        expect(File(e.path).readAsStringSync(), texts[e.id]);
      }
    });

    test('renaming a group renames the folder with all in it', () async {
      final app = await matched(['books/A/a.txt', 'books/A/B/b.txt']);
      await box.book('books/A/cover.jpg');
      await app.renameGroup('A', 'C');
      expect(box.has('books/C/a.txt'), isTrue);
      expect(box.has('books/C/B/b.txt'), isTrue);
      expect(box.has('books/C/cover.jpg'), isTrue);
      expect(box.hasFolder('books/A'), isFalse);
      expect(app.named('b.txt').folder, 'C/B');
      expect(app.named('b.txt').isMissing, isFalse);
    });

    test('a change of case only is a rename too', () async {
      final app = await matched(['books/poems/a.txt']);
      await app.renameGroup('poems', 'Poems');
      expect(app.allGroups, ['Poems']);
      expect(app.named('a.txt').path, box.at('books/Poems/a.txt'));
      expect(app.entries, hasLength(1));
    });

    test('deleting a group moves its files a level up', () async {
      final app = await matched(['books/A/a.txt', 'books/A/A/b.txt']);
      await app.deleteGroup('A');
      expect(box.has('books/a.txt'), isTrue);
      expect(box.has('books/A/b.txt'), isTrue);
      expect(app.named('a.txt').folder, '');
      expect(app.named('b.txt').folder, 'A');
      expect(app.allGroups, ['A']);
    });

    test('what is moved by hand is followed', () async {
      final app = await matched(['books/a.txt']);
      final id = app.named('a.txt').id;
      await Directory(box.at('books/hand')).create();
      await File(box.at('books/a.txt')).rename(box.at('books/hand/a.txt'));
      await app.scanFolder();
      expect(app.entries.single.id, id);
      expect(app.entries.single.folder, 'hand');
      expect(app.entries.single.isMissing, isFalse);
      expect(app.allGroups, ['hand']);
    });

    test('a second copy of a book does not take its place', () async {
      final app = await matched(['books/a.txt']);
      await box.book('books/copy/a.txt', text: File(box.at('books/a.txt')).readAsStringSync());
      await app.scanFolder();
      expect(app.entries.single.path, box.at('books/a.txt'));
      expect(app.entries.single.folder, '');
    });

    test('an open book moves and stays open at its tab', () async {
      final app = await matched(['books/a.txt']);
      await opened(app);
      expect(app.active!.reader, isNotNull);
      await app.moveToGroup([app.named('a.txt')], 'G');
      await opened(app);
      expect(app.active!.entry.path, box.at('books/G/a.txt'));
      expect(app.active!.reader, isNotNull);
    });

    test('turning it off leaves files and groups, and moves nothing more', () async {
      final app = await matched(['books/A/a.txt']);
      await app.setMirroring(false);
      await app.moveToGroup([app.named('a.txt')], 'B');
      expect(box.has('books/A/a.txt'), isTrue);
      expect(app.named('a.txt').folder, 'B');
    });

    test('another books folder is not matched unasked', () async {
      final app = await matched(['books/a.txt']);
      await app.useBooksFolder(Sandbox.picked(box.away).bookmark!);
      expect(app.isMirroring, isFalse);
      app.removeBooksFolder();
      expect(app.mirrorsFolders, isFalse);
    });

    test('reset turns it off and leaves the files where they are', () async {
      final app = await matched(['books/A/a.txt']);
      askResetGroups(app);
      expect(app.question!.text, contains('turned off'));
      await app.resetGroups();
      await app.scanFolder();
      expect(app.isMirroring, isFalse);
      expect(app.groups, isEmpty);
      expect(box.has('books/A/a.txt'), isTrue);
    });

    test('flattening brings every file to the top and keeps the groups', () async {
      final app = await matched(['books/A/a.txt', 'books/A/B/b.txt', 'books/c.txt']);
      // Not books of the library: a second copy, and something else.
      await box.book('books/D/a.txt', text: File(box.at('books/A/a.txt')).readAsStringSync());
      await box.book('books/E/cover.jpg');
      await app.scanFolder();
      askFlatten(app);
      expect(app.question!.title, 'Move all books out of subfolders?');
      await app.flattenFolders();
      expect(box.has('books/a.txt'), isTrue);
      expect(box.has('books/a (2).txt'), isTrue);
      expect(box.has('books/b.txt'), isTrue);
      expect(box.hasFolder('books/A'), isFalse);
      expect(box.hasFolder('books/D'), isFalse);
      expect(box.has('books/E/cover.jpg'), isTrue);
      expect(app.isMirroring, isFalse);
      expect(app.named('b.txt').folder, 'A/B');
      expect(app.entries.where((e) => e.isMissing), isEmpty);
    });
  });

  group('gathering', () {
    test('moves the files from elsewhere into the books folder', () async {
      final app = await appWith(
        ['away/one/a.txt', 'away/two/a.txt', 'books/c.txt'],
        withFolder: true,
      );
      final ids = {for (final e in app.entries) e.id};
      expect(app.booksOutside, hasLength(2));
      askGather(app);
      expect(app.question!.title, 'Move 2 files into the books folder?');
      await app.gatherBooks();
      expect(box.has('books/a.txt'), isTrue);
      expect(box.has('books/a (2).txt'), isTrue);
      expect(box.has('away/one/a.txt'), isFalse);
      expect(app.booksOutside, isEmpty);
      expect({for (final e in app.entries) e.id}, ids);
      final again = await box.app(withFolder: true);
      await again.checkFiles();
      expect(again.entries.where((e) => e.isMissing), isEmpty);
      expect(again.entries, hasLength(3));
    });

    test('puts them into the folders of their groups when folders are matched', () async {
      final app = await appWith(['away/a.txt'], withFolder: true);
      await app.moveToGroup([app.named('a.txt')], 'G');
      await app.setMirroring(true);
      await app.gatherBooks();
      expect(box.has('books/G/a.txt'), isTrue);
      expect(app.named('a.txt').folder, 'G');
    });

    test('says so when there is nothing to move', () async {
      final app = await appWith(['books/a.txt'], withFolder: true);
      askGather(app);
      expect(app.question, isNull);
      expect(app.notice, isNotNull);
    });
  });
}
