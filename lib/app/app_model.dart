import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge.dart';

import '../core/core.dart';
import '../core/native.dart';
import '../core/rust/api/books.dart' show OpenError, OpenFailure, hasCover, releaseMemory;
import '../core/rust/api/store.dart';
import '../core/rust/store.dart';
import '../reader/flow_reader.dart';
import '../reader/paged_reader.dart';
import '../reader/reader.dart';
import '../ui/platform.dart';
import '../ui/tokens.dart';
import 'books_folder.dart';
import 'groups.dart';
import 'split.dart';
import 'wallpaper.dart';

export '../core/rust/store.dart' show Cover;

part 'model/base.dart';
part 'model/books.dart';
part 'model/covers.dart';
part 'model/folder.dart';
part 'model/gallery_view.dart';
part 'model/groups.dart';
part 'model/input.dart';
part 'model/library.dart';
part 'model/marks.dart';
part 'model/progress.dart';
part 'model/readers.dart';
part 'model/settings.dart';
part 'model/tabs.dart';
part 'model/types.dart';

/// The library, the open tabs and everything that changes them. Each subject is a file
/// of `model/`.
class AppModel extends _Model
    with
        _Settings,
        _Progress,
        _Covers,
        _Tabs,
        _Marks,
        _Readers,
        _Books,
        _Library,
        _Folder,
        _Groups,
        _Input,
        _GalleryView {
  AppModel._(super.db, super.folder, super.titleBar);

  /// Reads what the first screen needs. Opens no book.
  static Future<AppModel> load({String library = ''}) async {
    // A name, not a path: it stays inside the app's own folder.
    if (library.contains('/') || library.startsWith('.')) library = '';
    final (start, _) = await (Native.start(), loadCore()).wait;
    Motion.isReduced = start.isMotionReduced;
    Native.onMotion = (to) => Motion.isReduced = to;
    final folder = library.isEmpty ? start.support : '${start.support}/$library';
    await Directory('$folder/covers').create(recursive: true);
    final db = await Library.open(path: '$folder/library.sqlite');
    final snapshot = await db.snapshot();
    final app = AppModel._(db, folder, start.titleBar);
    app.entries = [for (final b in snapshot.books) Entry(b)];
    for (final id in snapshot.tabs) {
      final entry = app.entries.where((e) => e.id == id.toInt()).firstOrNull;
      if (entry != null) app.tabs.add(BookTab(entry));
    }
    final settings = {for (final s in snapshot.settings) s.key: s.value};
    readLayout(settings['tabLayout'] ?? '', app.tabs, app.sides);
    app.sides.share = (double.tryParse(settings['splitShare'] ?? '') ?? .5).clamp(.2, .8);
    app._lastTab = int.tryParse(settings['activeTab'] ?? '');
    app.theme = settings['theme'] ?? 'system';
    if (app.theme != 'system') unawaited(Native.setAppearance(app.theme));
    app._last = int.tryParse(settings['activeBook'] ?? '');
    app.options = ReadingOptions.fromSettings(settings);
    app.textPaper = Paper.named(settings['textPaper'], Paper.auto);
    app.pagePaper = Paper.named(settings['pagePaper'], Paper.white);
    app.sortByTitle = settings['sort'] == 'title';
    app.pageGap = int.tryParse(settings['pageGap'] ?? '')?.clamp(0, 2);
    app.startedFirst = settings['startedFirst'] != '0';
    app.showsFormat = settings['showsFormat'] != '0';
    app.dragsPages = settings['dragPages'] == '1';
    app.showsStatus = settings['showStatus'] != '0';
    app.closesToGallery = settings['closeToGallery'] == '1';
    app.startedFromAll = settings['startedFromAll'] == '1';
    final scale = double.tryParse(settings['galleryScale'] ?? '');
    if (_GalleryView.galleryScales.contains(scale)) app.galleryScale = scale!;
    app._folderMark = settings['booksFolder'] ?? '';
    app.mirrorsFolders = settings['mirrorFolders'] == '1';
    app.groups.addAll(snapshot.folders);
    for (final mark in (settings['trashFolders'] ?? '').split(',')) {
      if (mark.isNotEmpty) app._trashFolders.add(base64Decode(mark));
    }
    app.wallpaper.read(settings);
    if (app.wallpaper.file.isNotEmpty) {
      // The window does not wait for it.
      unawaited(app.wallpaper.load(app._wallpaperPath).then((_) => app.notifyListeners()));
    }
    app.finishedLast = settings['finishedLast'] != '0';
    return app;
  }

  /// After the first frame: hear the outside world and catch up with the disk.
  Future<void> start() async {
    Native.onCommand = run;
    Native.onOpenFiles = openFiles;
    Native.onLookUp = (at, isForceClick) {
      hasForceClicked = isForceClick;
      _readerAt(at)?.lookUp(at);
    };
    Native.onZoom = (at, by) {
      if (_readerAt(at) case final reader?) {
        reader.zoomBy(math.exp(by / 200), reader.toView(at));
      }
    };
    Native.onFolderChanged = () => unawaited(scanFolder());
    Native.confirmLink = (url) => ask((
      title: 'Open this link?',
      text: url.length > 300 ? '${url.substring(0, 300)}…' : url,
      action: 'Open',
      run: () => unawaited(Native.openInBrowser(url)),
    ));
    // A quit must not leave the marks of work under way: they mean a crash.
    // It stays registered with the binding as long as the app runs.
    AppLifecycleListener(
      // Back from elsewhere, perhaps from putting books into the folder.
      onResume: () => unawaited(_watchFolder()),
      onExitRequested: () async {
        await _db.releaseMarks();
        return ui.AppExitResponse.exit;
      },
    );
    Native.onDropHover = (over) {
      isDropping = over;
      notifyListeners();
    };
    Native.onTitleBar = (m) {
      titleBar = m;
      notifyListeners();
    };
    HardwareKeyboard.instance.addHandler(_onEscape);
    addListener(_syncMenu);
    _syncMenu();
    await Native.ready();
    try {
      await checkFiles();
      await refreshHidden();
    } catch (e) {
      // The books folder is looked through all the same.
      debugPrint('check: ${messageOf(e)}');
    }
    await _watchFolder();
    await _makeCovers();
  }
}

String messageOf(Object e) => switch (e) {
  AnyhowException(:final message) => message.split('\n').first,
  // The panic itself is written down on the other side, see `panic_log.rs`.
  PanicException(:final message) => _panicked(message),
  OpenError(:final message) => message,
  _ => '$e',
};

String _panicked(String message) {
  debugPrint('panic: $message');
  return 'The file is damaged.';
}
