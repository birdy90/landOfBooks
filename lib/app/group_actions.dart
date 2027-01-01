/// The menus and questions about groups and their files.
library;

import 'dart:async';
import 'dart:ui';

import '../core/native.dart';
import '../ui/short_path.dart';
import 'app_model.dart';
import 'groups.dart';

String _files(int n) => n == 1 ? '1 file' : '$n files';

/// Where a book can go: the top, any group, or a new one.
Future<void> showMoveToMenu(AppModel app, List<Entry> books, Offset at) async {
  final places = ['', ...app.allGroups];
  final from = {for (final e in books) e.folder};
  Future<void> move(String group) async {
    // Once moved, they are no longer where they were picked.
    app.stopPicking();
    await app.moveToGroup(books, group);
  }

  final chosen = await Native.popUpMenu(
    [
      for (final g in places) g.isEmpty ? 'Library' : groupLabel(g),
      '-',
      'New Group…',
    ],
    at,
    checked: [if (from.length == 1) places.indexOf(from.single)],
  );
  if (chosen == null) return;
  if (chosen < places.length) {
    await move(places[chosen]);
  } else {
    askNewGroup(app, then: (group) => unawaited(move(group)));
  }
}

void askNewGroup(AppModel app, {void Function(String group)? then}) {
  final parent = app.shelf;
  app.prompt((
    title: parent.isEmpty ? 'New Group' : 'New Group in “${nameOfGroup(parent)}”',
    initial: '',
    action: 'Create',
    run: (name) async {
      if (await app.createGroup(name, parent: parent)) {
        then?.call(childGroup(parent, name.trim()));
      }
    },
  ));
}

Future<void> showGroupMenu(AppModel app, String group, Offset at) async {
  final chosen = await Native.popUpMenu(['Rename…', 'Move to…', '-', 'Delete Group…'], at);
  switch (chosen) {
    case 0:
      app.prompt((
        title: 'Rename Group',
        initial: nameOfGroup(group),
        action: 'Rename',
        run: (name) => unawaited(app.renameGroup(group, name)),
      ));
    case 1:
      final places = [
        '',
        for (final g in app.allGroups)
          if (!isInGroup(g, group)) g,
      ];
      final to = await Native.popUpMenu(
        [for (final g in places) g.isEmpty ? 'Library' : groupLabel(g)],
        at,
        checked: [places.indexOf(parentOfGroup(group))],
      );
      if (to != null) await app.moveGroup(group, places[to]);
    case 3:
      askDeleteGroup(app, group);
  }
}

void askDeleteGroup(AppModel app, String group) {
  final parent = parentOfGroup(group);
  final to = parent.isEmpty ? 'the top of the library' : '“${nameOfGroup(parent)}”';
  app.ask((
    title: 'Delete the group “${nameOfGroup(group)}”?',
    text:
        'Its books and groups move to $to.'
        '${app.isMirroring ? ' Their files in the books folder move there too.' : ' No file is touched.'}',
    action: 'Delete Group',
    run: () => unawaited(app.deleteGroup(group)),
  ));
}

void askGather(AppModel app) {
  final folder = app.booksFolder;
  if (folder == null || app.isMovingFiles) return;
  final count = app.booksOutside.length;
  if (count == 0) return app.say('All books are in the folder already.');
  app.ask((
    title: 'Move ${_files(count)} into the books folder?',
    text:
        'The files are moved from their places to ${shortPath(folder)}'
        '${app.isMirroring ? ', into the folders of their groups' : ''}. '
        'Reading progress, bookmarks and notes stay.',
    action: 'Move Files',
    run: () => unawaited(app.gatherBooks()),
  ));
}

void askMirroring(AppModel app) {
  if (app.isMovingFiles) return;
  if (app.isMirroring) {
    unawaited(app.setMirroring(false));
    return;
  }
  final count = app.booksToArrange.length;
  if (count == 0) {
    unawaited(app.setMirroring(true));
    return;
  }
  app.ask((
    title: 'Move ${_files(count)} into subfolders?',
    text:
        'Files in the books folder will be moved into subfolders that match their groups. '
        'Files outside it are not touched.',
    action: 'Move Files',
    run: () => unawaited(app.setMirroring(true)),
  ));
}

void askFlatten(AppModel app) {
  if (app.booksFolder == null || app.isMovingFiles) return;
  app.ask((
    title: 'Move all books out of subfolders?',
    text:
        'Book files will be moved out of all subfolders to the top of the books folder, and '
        'folders left empty are removed. Groups in the library stay, but are no longer '
        'matched with folders.',
    action: 'Move Files',
    run: () => unawaited(app.flattenFolders()),
  ));
}

void askResetGroups(AppModel app) {
  if (app.isMovingFiles) return;
  app.ask((
    title: 'Remove all groups?',
    text:
        'Every group is removed and all books go back to the top of the library. Files stay '
        'where they are on disk.'
        '${app.mirrorsFolders ? ' Matching with subfolders is turned off.' : ''}',
    action: 'Remove Groups',
    run: () => unawaited(app.resetGroups()),
  ));
}
