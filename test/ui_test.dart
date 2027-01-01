/// The window as the user sees it: the gallery, its groups, tabs, settings and a book.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:landofbooks/app/app_model.dart';
import 'package:landofbooks/app/shell.dart';
import 'package:landofbooks/gallery/gallery.dart';
import 'package:landofbooks/reader/paged_reader.dart';
import 'package:landofbooks/reader/reader.dart';
import 'package:landofbooks/ui/controls.dart';
import 'package:landofbooks/ui/tokens.dart';

import 'support/app.dart';

/// The test's own font is far wider than a real one, and would overflow the rows.
Future<void> loadFonts() async {
  final bytes = File('assets/fonts/literata/Literata.ttf').readAsBytesSync();
  for (final family in [uiFont, 'FlutterTest', 'Charter', 'Literata']) {
    await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  }
}

extension on WidgetTester {
  /// Lets the files and the database do their work, and draws what came of it.
  Future<void> settle() async {
    // Each step of work on files needs a turn of its own.
    for (var i = 0; i < 80; i++) {
      await runAsync(() => Future<void>.delayed(const Duration(milliseconds: 3)));
      await pump(const Duration(milliseconds: 20));
    }
  }

  Future<void> click(Finder what) async {
    await tap(what);
    await settle();
  }

  Finder button(String label) => find.bySemanticsLabel(label).first;
}

void main() {
  late Sandbox box;
  late AppModel app;

  Future<void> start(
    WidgetTester tester, {
    List<String> books = const [],
    bool withFolder = false,
  }) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await loadFonts();
      box = await Sandbox.make();
      app = await box.app(withFolder: withFolder);
      for (final path in books) {
        await app.openFiles([
          Sandbox.picked(await (path.endsWith('.cbz') ? box.comic(path) : box.book(path))),
        ]);
      }
      app.select(null);
    });
    await tester.pumpWidget(LandOfBooksApp(app));
    await tester.settle();
  }

  Future<void> end(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    // Open books keep a timer going until they are closed.
    for (final tab in [...app.tabs]) {
      app.close(tab);
    }
    // The timers of notices and of resting books.
    await tester.pump(const Duration(minutes: 11));
    await tester.pump(const Duration(seconds: 2));
    await tester.runAsync(() => box.remove());
  }

  testWidgets('an empty library offers to open a book', (tester) async {
    await start(tester);
    expect(find.text('No books yet'), findsOneWidget);
    await end(tester);
  });

  testWidgets('a new group is named, filled and opened', (tester) async {
    await start(tester, books: ['away/alpha.cbz', 'away/beta.cbz']);
    await tester.click(tester.button('New group'));
    await tester.enterText(find.byType(EditableText).last, 'Novels');
    await tester.click(find.text('Create'));
    expect(find.byType(GroupTile), findsOneWidget);
    expect(find.text('0 books'), findsOneWidget);

    box.picks.add('Novels');
    await tester.runAsync(() => app.moveToGroup([app.named('alpha.cbz')], 'Novels'));
    await tester.settle();
    expect(find.byType(BookTile), findsOneWidget);
    expect(find.text('1 book'), findsOneWidget);

    await tester.click(find.byType(GroupTile));
    expect(app.shelf, 'Novels');
    expect(find.byType(BookTile), findsOneWidget);
    expect(find.text('Library'), findsOneWidget);
    await tester.click(tester.button('Up one level'));
    expect(app.shelf, '');

    // A search looks into the groups too.
    await tester.enterText(find.byType(EditableText).first, 'alpha');
    await tester.settle();
    expect(find.byType(BookTile), findsOneWidget);
    expect(find.byType(GroupTile), findsNothing);
    await end(tester);
  });

  testWidgets('a group is renamed and deleted from its menu', (tester) async {
    await start(tester, books: ['away/alpha.cbz']);
    await tester.runAsync(() => app.moveToGroup([app.named('alpha.cbz')], 'Old'));
    await tester.settle();

    box.picks.add('Rename…');
    await tester.tap(find.byType(GroupTile), buttons: 2);
    await tester.settle();
    await tester.enterText(find.byType(EditableText).last, 'New');
    await tester.click(find.text('Rename'));
    expect(app.allGroups, ['New']);

    box.picks.add('Delete Group…');
    await tester.tap(find.byType(GroupTile), buttons: 2);
    await tester.settle();
    await tester.click(find.text('Delete Group'));
    expect(find.byType(GroupTile), findsNothing);
    expect(find.byType(BookTile), findsOneWidget);
    await end(tester);
  });

  testWidgets('books and groups are dragged onto groups', (tester) async {
    await start(tester, books: ['away/alpha.cbz', 'away/beta.cbz']);
    await tester.runAsync(() async {
      await app.createGroup('Novels');
      await app.createGroup('Comics');
    });
    await tester.settle();

    Future<void> drag(Finder what, Finder to) async {
      final gesture = await tester.startGesture(
        tester.getCenter(what),
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveBy(const Offset(0, 20));
      await tester.pump();
      await gesture.moveTo(tester.getCenter(to));
      await tester.pump();
      await gesture.up();
      await tester.settle();
    }

    Finder book(String name) =>
        find.byWidgetPredicate((w) => w is BookTile && w.entry == app.named(name));
    Finder group(String path) => find.byKey(ValueKey('group $path'));

    await drag(book('alpha.cbz'), group('Novels'));
    expect(app.named('alpha.cbz').folder, 'Novels');
    expect(find.text('1 book'), findsOneWidget);

    await drag(group('Comics'), group('Novels'));
    expect(app.allGroups, ['Novels', 'Novels/Comics']);
    expect(find.text('1 book, 1 group'), findsOneWidget);

    // Out of a group, onto the path above it.
    await tester.click(group('Novels'));
    await drag(book('alpha.cbz'), find.text('Library'));
    expect(app.named('alpha.cbz').folder, '');
    await drag(group('Novels/Comics'), find.text('Library'));
    expect(app.allGroups, ['Comics', 'Novels']);

    // A click that shakes a little is still a click.
    await tester.click(find.text('Library'));
    final gesture = await tester.startGesture(
      tester.getCenter(group('Novels')),
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveBy(const Offset(3, 2));
    await gesture.up();
    await tester.settle();
    expect(app.shelf, 'Novels');
    await end(tester);
  });

  testWidgets('a book dragged to another part of the gallery changes its progress', (tester) async {
    await start(tester, books: ['away/alpha.cbz', 'away/beta.cbz']);
    // Whatever opening them saved, both start out unread.
    await tester.runAsync(() async {
      await app.resetProgress(app.named('alpha.cbz'));
      await app.resetProgress(app.named('beta.cbz'));
    });
    await tester.settle();

    Finder book(String name) =>
        find.byWidgetPredicate((w) => w is BookTile && w.entry == app.named(name));

    /// Drags to where [to] says, asked once the book is in the hand.
    Future<void> drag(String name, Offset Function() to) async {
      final gesture = await tester.startGesture(
        tester.getCenter(book(name)),
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveBy(const Offset(0, 20));
      await tester.pump();
      await gesture.moveTo(to());
      await tester.pump();
      await gesture.up();
      await tester.settle();
    }

    Offset on(String text) => tester.getCenter(find.text(text));

    // Nothing is read or started yet: both have a place to drop on.
    await drag('alpha.cbz', () => on('Drop here to mark as read'));
    expect(app.named('alpha.cbz').isFinished, isTrue);
    expect(find.text('Finished'), findsOneWidget);
    await drag('beta.cbz', () => on('Drop here to mark as started'));
    expect(app.named('beta.cbz').isStarted, isTrue);
    expect(app.named('beta.cbz').isFinished, isFalse);

    // Now the parts themselves take the books.
    Offset beside(String name) => tester.getCenter(book(name)) + const Offset(400, 0);
    await drag('beta.cbz', () => beside('alpha.cbz'));
    expect(app.named('beta.cbz').isFinished, isTrue);
    await drag('beta.cbz', () => on('Drop here to reset progress'));
    expect(app.named('beta.cbz').isStarted, isFalse);
    expect(app.question, isNull);

    // A book with a place in it is asked about first.
    app.named('alpha.cbz').place = (chapter: 2, offset: 0);
    await drag('alpha.cbz', () => beside('beta.cbz'));
    expect(app.named('alpha.cbz').isFinished, isTrue);
    await tester.click(find.text('Reset Progress'));
    expect(app.named('alpha.cbz').isStarted, isFalse);

    // Without the parting there is nowhere to drop.
    app.setGrouping(started: false, finished: false);
    await tester.settle();
    final gesture = await tester.startGesture(
      tester.getCenter(book('alpha.cbz')),
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveBy(const Offset(0, 20));
    await tester.pump();
    expect(find.textContaining('Drop'), findsNothing);
    await gesture.up();
    await tester.settle();
    await end(tester);
  });

  testWidgets('the top can show the started books of all groups', (tester) async {
    await start(tester, books: ['away/alpha.cbz', 'away/beta.cbz']);
    await tester.runAsync(() async {
      await app.resetProgress(app.named('beta.cbz'));
      app.markAsStarted(app.named('alpha.cbz'));
      await app.moveToGroup([app.named('alpha.cbz'), app.named('beta.cbz')], 'Novels');
    });
    await tester.settle();
    expect(find.byType(BookTile), findsNothing);

    await tester.click(tester.button('Settings'));
    await tester.click(
      find.byWidgetPredicate((w) => w is Switch && w.label == 'Include Books from Groups'),
    );
    expect(app.startedFromAll, isTrue);
    expect(tester.widget<BookTile>(find.byType(BookTile)).entry, app.named('alpha.cbz'));
    expect(find.text('2 books'), findsOneWidget);

    // Without a part for the started books there is nothing to gather them in.
    app.setGrouping(started: false);
    await tester.settle();
    expect(find.byType(BookTile), findsNothing);
    expect(find.text('Include Books from Groups'), findsNothing);
    await end(tester);
  });

  testWidgets('covers are made larger and smaller, and the size is kept', (tester) async {
    await start(tester, books: ['away/alpha.cbz']);
    Size cover() => tester.getSize(find.byType(BookCover));
    Size tile() => tester.getSize(find.byType(BookTile));
    final usual = tile().width;

    final search = tester.getRect(find.byType(Field));
    final first = tester.getTopLeft(find.byType(BookTile));
    await tester.click(tester.button('Settings'));
    await tester.click(tester.button('More cover size'));
    // Only the covers change: what is around them stays where it was.
    expect(tester.getRect(find.byType(Field)), search);
    app.run('settings');
    await tester.settle();
    expect(tester.getTopLeft(find.byType(BookTile)).dy, first.dy);
    expect(app.galleryScale, 1.2);
    expect(tile().width, closeTo(usual * 1.2, .5));
    // The commands of the menu do the same while no book is on screen.
    app.run('zoomOut');
    app.run('zoomOut');
    await tester.settle();
    expect(tile().width, closeTo(usual * .85, .5));
    expect(cover(), isNot(Size.zero));
    final again = (await tester.runAsync(() => box.app()))!;
    expect(again.galleryScale, .85);
    app.run('zoomReset');
    await tester.settle();
    expect(tile().width, usual);
    await end(tester);
  });

  testWidgets('larger text of the system has room in the gallery', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await start(tester, books: ['away/alpha.cbz']);
    await tester.runAsync(() => app.createGroup('Novels'));
    app.zoomGallery(-2);
    await tester.settle();
    expect(tester.takeException(), isNull);
    await end(tester);
  });

  testWidgets('several books are picked, moved and removed together', (tester) async {
    await start(tester, books: ['away/a.cbz', 'away/b.cbz', 'away/c.cbz', 'away/d.cbz']);
    Finder book(String name) =>
        find.byWidgetPredicate((w) => w is BookTile && w.entry == app.named(name));
    List<String> picked() => [for (final e in app.picked) e.title]..sort();
    final modifier = Platform.isMacOS ? LogicalKeyboardKey.metaLeft : LogicalKeyboardKey.controlLeft;
    Future<void> clickWith(LogicalKeyboardKey key, String name) async {
      await tester.sendKeyDownEvent(key);
      await tester.tap(book(name));
      await tester.sendKeyUpEvent(key);
      await tester.settle();
    }

    // The circle in the corner of a cover begins.
    await tester.click(find.bySemanticsLabel('Select a'));
    expect(app.active, isNull);
    expect(picked(), ['a']);
    await clickWith(LogicalKeyboardKey.shiftLeft, 'c.cbz');
    expect(picked(), ['a', 'b', 'c']);
    await tester.click(book('b.cbz'));
    expect(picked(), ['a', 'c']);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.settle();
    expect(app.isPicking, isFalse);
    expect(picked(), isEmpty);

    // Without "Select": a click with the modifier begins.
    await clickWith(modifier, 'a.cbz');
    await tester.click(book('b.cbz'));
    box.picks.add('New Group…');
    await tester.click(find.text('Move to Group…'));
    await tester.enterText(find.byType(EditableText).last, 'Pile');
    await tester.click(find.text('Create'));
    expect([app.named('a.cbz').folder, app.named('b.cbz').folder], ['Pile', 'Pile']);
    expect(app.isPicking, isFalse);

    // Dragged together onto a group.
    await clickWith(modifier, 'c.cbz');
    await tester.click(book('d.cbz'));
    final gesture = await tester.startGesture(
      tester.getCenter(book('c.cbz')),
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveBy(const Offset(0, 20));
    await tester.pump();
    expect(find.textContaining('Drop here'), findsNothing);
    await gesture.moveTo(tester.getCenter(find.byType(GroupTile)));
    await tester.pump();
    await gesture.up();
    await tester.settle();
    expect(app.named('c.cbz').folder, 'Pile');
    expect(app.named('d.cbz').folder, 'Pile');

    await tester.click(find.byType(GroupTile));
    await tester.click(find.bySemanticsLabel('Select a'));
    await tester.click(find.text('Pick All'));
    expect(app.picked, hasLength(4));
    box.picks.add('Remove 4 Books from Library');
    await tester.tap(book('a.cbz'), buttons: 2);
    await tester.settle();
    expect(app.entries, isEmpty);
    expect(app.hidden, hasLength(4));
    expect(box.has('away/a.cbz'), isTrue, reason: 'no file is deleted');
    expect(app.isPicking, isFalse);
    await end(tester);
  });

  testWidgets('the plus of the tabs shows the gallery and asks for no file', (tester) async {
    await start(tester, books: ['away/alpha.cbz']);
    await tester.click(find.byType(BookTile));
    expect(app.active, isNotNull);
    await tester.click(tester.button('New tab'));
    expect(app.active, isNull);
    expect(app.tabs, hasLength(1));
    expect(find.byType(BookTile).hitTestable(), findsOneWidget);
    await end(tester);
  });

  testWidgets('the settings offer the work on files only with a books folder', (tester) async {
    await start(tester, books: ['away/alpha.cbz']);
    await tester.click(tester.button('Settings'));
    await tester.click(find.text('Library').last);
    expect(find.text('Books Folder'), findsOneWidget);
    expect(find.text('Move All Books into This Folder'), findsNothing);
    expect(find.text('Remove All Groups'), findsNothing);
    await end(tester);
  });

  testWidgets('files are gathered, grouped, flattened and reset from the settings', (tester) async {
    await start(tester, books: ['away/alpha.cbz'], withFolder: true);
    await tester.click(tester.button('Settings'));
    await tester.click(find.text('Library').last);

    await tester.click(find.text('Move All Books into This Folder'));
    await tester.click(find.text('Cancel'));
    expect(box.has('away/alpha.cbz'), isTrue);
    await tester.click(find.text('Move All Books into This Folder'));
    await tester.click(find.text('Move Files'));
    expect(box.has('books/alpha.cbz'), isTrue);

    await tester.click(find.byWidgetPredicate((w) => w is Switch && w.label == 'Keep Groups as Subfolders'));
    expect(app.isMirroring, isTrue);
    await tester.runAsync(() => app.moveToGroup([app.named('alpha.cbz')], 'Sub'));
    await tester.settle();
    expect(box.has('books/Sub/alpha.cbz'), isTrue);

    await tester.click(find.text('Move All Books Out of Subfolders'));
    await tester.click(find.text('Move Files'));
    expect(box.has('books/alpha.cbz'), isTrue);
    expect(app.isMirroring, isFalse);
    expect(app.allGroups, ['Sub']);

    await tester.click(find.text('Remove All Groups'));
    await tester.click(find.text('Remove Groups'));
    expect(app.allGroups, isEmpty);
    await end(tester);
  });

  testWidgets('one button in the title bar opens the settings everywhere', (tester) async {
    await start(tester, books: ['away/alpha.cbz']);
    expect(find.bySemanticsLabel('Settings'), findsOneWidget);
    await tester.click(tester.button('Settings'));
    expect(find.text('Sort Books By'), findsOneWidget);
    await tester.click(find.text('Display'));
    expect(find.text('All text books: EPUB, FB2, MOBI and others'), findsOneWidget);
    expect(find.text('All page books: PDF, DjVu and comics'), findsOneWidget);
    await tester.ensureVisible(find.text('Large'));
    await tester.click(find.text('Large'));
    expect(app.pageGap, 2);
    app.run('settings');
    await tester.settle();
    await tester.click(find.byType(BookTile));
    expect(find.bySemanticsLabel('Settings'), findsOneWidget);
    await tester.click(tester.button('Settings'));
    expect(find.text('This book only'), findsOneWidget);
    expect(find.text('Sort Books By'), findsNothing);
    await end(tester);
  });

  /// A book on screen, with its first page ready.
  Future<PagedReader> openLong(WidgetTester tester) async {
    await start(tester);
    await tester.runAsync(() async {
      await app.openFiles([Sandbox.picked(await box.comic('away/long.cbz', pages: 4))]);
    });
    await tester.settle();
    return app.active!.reader! as PagedReader;
  }

  testWidgets('a mouse drag moves a zoomed page only when switched on', (tester) async {
    final reader = await openLong(tester);
    Future<Rect> drag() async {
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(reader.pageKey)),
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveBy(const Offset(40, 30));
      await gesture.moveBy(const Offset(40, 30));
      await gesture.up();
      await tester.settle();
      return reader.boxes.first.$2;
    }

    reader.zoomTo(4);
    await tester.settle();
    final before = reader.boxes.first.$2;
    expect(await drag(), before);
    app.setDragsPages(true);
    await tester.settle();
    expect(await drag(), isNot(before));
    await end(tester);
  });

  testWidgets('the zoom is dragged by its number and fitted to the width', (tester) async {
    final reader = await openLong(tester);
    final page = find.byKey(reader.pageKey);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(page));
    // Near the bottom, so that the bar shows.
    await mouse.moveTo(tester.getBottomLeft(page) + const Offset(300, -20));
    await tester.settle();

    await tester.drag(find.text('100%'), const Offset(140, 0), kind: PointerDeviceKind.mouse);
    await tester.settle();
    expect(reader.look.zoom, closeTo(2, .05));

    reader.zoomStep(0);
    await tester.settle();
    await tester.click(tester.button('Fit to Window Width'));
    final boxes = reader.boxes;
    final width = boxes.last.$2.right - boxes.first.$2.left;
    expect(width, closeTo(tester.getSize(page).width, 1));
    await mouse.removePointer();
    await end(tester);
  });

  testWidgets('an own picture is cleared with its cross', (tester) async {
    await start(tester);
    await tester.runAsync(() async {
      final picture = File(box.at('away/wall.png'));
      await picture.writeAsBytes(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
        ),
      );
      await app.useWallpaper(picture.path);
    });
    await tester.settle();
    await tester.click(tester.button('Settings'));
    await tester.click(find.text('Wallpaper').first);
    await tester.click(tester.button('Remove the picture'));
    expect(app.wallpaper.image, isNull);
    expect(app.wallpaper.isOn, isFalse);
    expect(find.text('Choose…'), findsOneWidget);
    expect(Directory(box.at('support/wallpaper')).listSync(), isEmpty);
    await end(tester);
  });

  testWidgets('a removed book waits on its own page', (tester) async {
    await start(tester, books: ['away/alpha.cbz']);
    box.picks.add('Remove from Library');
    await tester.tap(find.byType(BookTile), buttons: 2);
    await tester.settle();
    expect(app.entries, isEmpty);
    await tester.click(find.text('Hidden & Missing'));
    await tester.click(find.text('Restore All'));
    await tester.click(find.text('Restore All').last);
    expect(app.entries, hasLength(1));
    await end(tester);
  });

  testWidgets('a title is changed in its sheet', (tester) async {
    await start(tester, books: ['away/alpha.cbz']);
    box.picks.add('Title and Cover…');
    await tester.tap(find.byType(BookTile), buttons: 2);
    await tester.settle();
    await tester.enterText(find.byType(EditableText).last, 'Omega');
    await tester.click(find.text('Done'));
    expect(app.entries.single.title, 'Omega');
    expect(find.text('Omega'), findsWidgets);
    await end(tester);
  });

  testWidgets('a comic is read: pages, bookmarks, the side panel and settings', (tester) async {
    await start(tester);
    await tester.runAsync(() async {
      await app.openFiles([Sandbox.picked(await box.comic('away/long.cbz', pages: 12))]);
    });
    await tester.settle();
    final reader = app.active!.reader! as PagedReader;
    final first = reader.globalPage;

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.settle();
    expect(reader.globalPage, isNot(first));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.settle();
    expect(reader.globalPage, first);

    await tester.runAsync(app.toggleBookmark);
    await tester.settle();
    expect(reader.marks, hasLength(1));
    await tester.runAsync(app.toggleBookmark);
    await tester.settle();
    expect(reader.marks, isEmpty);

    for (final command in ['contents', 'marks']) {
      app.run(command);
      await tester.settle();
      expect(app.panel, isNotNull, reason: command);
    }
    app.run('settings');
    await tester.settle();
    expect(find.text('Space Between Pages'), findsOneWidget);
    await tester.click(find.text('Large'));
    expect(app.pageGap, 2);

    // The rest is a tab away.
    expect(find.text('Sort Books By'), findsNothing);
    await tester.click(find.text('General'));
    for (final title in ['Sort Books By', 'File Type on Covers', 'Appearance', 'Drag Pages with Mouse']) {
      expect(find.text(title), findsOneWidget, reason: title);
    }
    await tester.click(find.text('Library'));
    expect(find.text('Books Folder'), findsOneWidget);
    await tester.click(find.text('Wallpaper').first);
    expect(find.text('Own Picture'), findsOneWidget);
    await end(tester);
  });

  group('reading and settings', () {
    Future<PagedReader> openComic(WidgetTester tester) async {
      await start(tester);
      await tester.runAsync(() async {
        await app.openFiles([Sandbox.picked(await box.comic('away/long.cbz', pages: 12))]);
      });
      await tester.settle();
      return app.active!.reader! as PagedReader;
    }

    testWidgets('the first page is alone only with two pages side by side', (tester) async {
      final reader = await openComic(tester);
      reader.setPages(coverAlone: true, spread: Spread.two);
      await tester.settle();
      expect(reader.isCoverAlone, isTrue);
      expect(reader.boxes, hasLength(1));
      for (final spread in [Spread.one, Spread.auto]) {
        reader.setPages(spread: spread);
        await tester.settle();
        expect(reader.isCoverAlone, isFalse, reason: '$spread');
      }
      // The choice itself is kept for the two pages.
      expect(reader.look.coverAlone, isTrue);
      await end(tester);
    });

    testWidgets('pages turn up and down by the arrows and the wheel', (tester) async {
      final reader = await openComic(tester);
      reader.setPages(spread: Spread.one);
      await tester.settle();
      final first = reader.globalPage;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.settle();
      expect(reader.globalPage, first + 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.settle();
      expect(reader.globalPage, first);

      final mouse = TestPointer(1, PointerDeviceKind.mouse)
        ..hover(tester.getCenter(find.byKey(reader.pageKey)));
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, 60)));
      await tester.settle();
      expect(reader.globalPage, first + 1);
      await end(tester);
    });

    testWidgets('a page fitted to the width stays so until zoomed', (tester) async {
      final reader = await openComic(tester);
      reader.setPages(spread: Spread.one);
      await tester.settle();
      reader.fitWidth();
      await tester.settle();
      double width() => reader.boxes.last.$2.right - reader.boxes.first.$2.left;
      double view() => tester.getSize(find.byKey(reader.pageKey)).width;
      expect(width(), closeTo(view(), 1));
      expect(reader.panBy(const Offset(-50, 0)), isFalse);

      tester.view.physicalSize = const Size(900, 900);
      await tester.settle();
      expect(width(), closeTo(view(), 1));

      reader.zoomStep(0);
      await tester.settle();
      expect(width(), lessThan(view()));
      await end(tester);
    });

    testWidgets('a note is a rectangle, and closed with a key', (tester) async {
      final reader = await openComic(tester);
      app.run('addNote');
      await tester.settle();
      final centre = tester.getCenter(find.byKey(reader.pageKey));
      final gesture = await tester.startGesture(
        centre - const Offset(60, 40),
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveTo(centre);
      await gesture.moveTo(centre + const Offset(60, 40));
      await gesture.up();
      await tester.settle();

      final note = app.openNote!;
      final area = reader.areaOf(note)!;
      expect(area.width, closeTo(120, 1));
      expect(area.height, closeTo(80, 1));
      await tester.enterText(find.byType(EditableText).last, 'Here');
      final modifier = Platform.isMacOS ? LogicalKeyboardKey.metaLeft : LogicalKeyboardKey.controlLeft;
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(modifier);
      await tester.settle();
      expect(app.openNote, isNull);

      // The database has the size too.
      final again = (await tester.runAsync(() async {
        final other = await box.app();
        final tab = other.tabs.single;
        other.select(tab);
        await Future<void>.delayed(const Duration(milliseconds: 500));
        final marks = [...?tab.reader?.marks];
        other.close(tab);
        return marks;
      }))!;
      expect(again.single.body, 'Here');
      expect([again.single.width, again.single.height], [note.width, note.height]);
      await end(tester);
    });

    testWidgets('the status bar can be hidden', (tester) async {
      await openComic(tester);
      final number = find.textContaining(' of 12');
      expect(number, findsWidgets);
      final before = number.evaluate().length;
      app.setShowsStatus(false);
      await tester.settle();
      expect(number.evaluate().length, lessThan(before));
      expect((await tester.runAsync(box.app))!.showsStatus, isFalse);
      await end(tester);
    });

    testWidgets('closing a tab goes to the next one or to the gallery', (tester) async {
      await start(tester, books: ['away/a.cbz', 'away/b.cbz', 'away/c.cbz']);
      app.select(app.tabs[1]);
      await tester.settle();
      app.close(app.active!);
      await tester.settle();
      expect(app.active, isNotNull);

      app.setClosesToGallery(true);
      app.close(app.active!);
      await tester.settle();
      expect(app.active, isNull);
      expect(app.tabs, hasLength(1));
      await end(tester);
    });
  });
}
