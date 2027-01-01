import 'dart:ui';

import '../core/native.dart';
import 'app_model.dart';
import 'group_actions.dart';
import '../ui/platform.dart';

/// The context menu of a book: in the gallery, on its tab and while reading it.
Future<void> showBookMenu(AppModel app, Entry entry, Offset at, {BookTab? tab}) async {
  // On one of several picked books the menu is about all of them.
  final count = app.picked.length;
  if (tab == null && app.active == null && count > 1 && app.isPicked(entry)) {
    final chosen = await Native.popUpMenu([
      'Move $count Books to Group…',
      '-',
      'Remove $count Books from Library',
    ], at);
    if (chosen == 0) await showMoveToMenu(app, app.picked, at);
    if (chosen == 2) await app.removePicked();
    return;
  }
  final actions = <(String, VoidCallback)>[
    // A file that is no book has only its tab.
    if (entry.id > 0) ...[
      if (app.active?.entry != entry) ('Open', () => app.openBook(entry)),
      if (tab == null && app.tabs.isNotEmpty)
        ('Open in Split View', () => app.openBeside(entry)),
      if (tab != null) ...[
        (
          tab.isRight ? 'Move Tab to the Left' : 'Move Tab to the Right',
          () => app.moveToSide(tab, isRight: !tab.isRight),
        ),
        ('Open a Second View', () => app.openCopy(tab)),
      ],
      ('Title and Cover…', () => app.edit(entry)),
      ('Move to Group…', () => showMoveToMenu(app, [entry], at)),
      if (!entry.isFinished) ('Mark as Read', () => app.markAsRead(entry)),
      if (entry.isStarted) ('Reset Progress', () => app.resetProgress(entry)),
      if (entry.isMissing)
        ('Locate…', () => app.locate(entry))
      else
        ('Show in $fileManager', () => Native.revealInFinder(entry.path)),
    ],
    if (tab != null) ('Close Tab', () => app.close(tab)),
    if (entry.id > 0) ...[('-', () {}), ('Remove from Library', () => app.remove(entry))],
  ];
  final chosen = await Native.popUpMenu([for (final (title, _) in actions) title], at);
  if (chosen != null) actions[chosen].$2();
}
