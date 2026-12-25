import 'dart:io';

import 'package:flutter/services.dart';

import 'desktop.dart';

/// A file the system lets the app read, and the bookmark that keeps this right after
/// a restart. Without a bookmark the file cannot be opened.
typedef PickedFile = ({String path, Uint8List? bookmark});

/// Height of the title bar and the space the traffic lights take.
typedef TitleBarMetrics = ({double height, double lights});

/// The system side of the app: AppKit on macOS, see [Desktop] for the others. Positions are logical pixels in the Flutter view.
abstract final class Native {
  static const _channel = MethodChannel('landofbooks/native');

  /// Stands in for AppKit on Linux and Windows.
  /// A test sets it to null, to answer the calls in its place.
  static Desktop? desktop = Platform.isMacOS ? null : Desktop();

  static Future<T?> _invoke<T>(String method, [Object? args]) async => desktop == null
      ? _channel.invokeMethod<T>(method, args)
      : await desktop!.handle(method, args) as T?;

  static Future<Map<String, T>?> _map<T>(String method) async =>
      (await _invoke<Map<Object?, Object?>>(method))?.cast<String, T>();

  /// The user asks for the definition of the word at a position: by a double click, a
  /// force click, a three-finger tap or Control-Command-D.
  static void Function(Offset position, bool isForceClick)? onLookUp;

  /// Called with the name of a menu command.
  static void Function(String name)? onCommand;

  /// Files dropped on the window or opened from Finder or the Dock.
  static void Function(List<PickedFile> files)? onOpenFiles;
  static void Function(bool over)? onDropHover;

  /// Something happened in the watched folder.
  static void Function()? onFolderChanged;

  /// The wheel with Command. Positive is in.
  static void Function(Offset at, double by)? onZoom;
  static void Function(TitleBarMetrics metrics)? onTitleBar;

  /// Reduce Motion in System Settings.
  static void Function(bool isReduced)? onMotion;

  static void listen() {
    if (desktop case final d?) return d.listen();
    _channel.setMethodCallHandler((call) async {
      final args = call.arguments;
      switch (call.method) {
        case 'lookUpAt':
          onLookUp?.call(
            Offset(args['x'] as double, args['y'] as double),
            args['source'] == 'force click',
          );
        case 'command':
          onCommand?.call(args as String);
        case 'openFiles':
          onOpenFiles?.call(_files(args));
        case 'folderChanged':
          onFolderChanged?.call();
        case 'zoom':
          onZoom?.call(Offset(args['x'] as double, args['y'] as double), args['by'] as double);
        case 'dropHover':
          onDropHover?.call(args as bool);
        case 'titleBar':
          onTitleBar?.call(_metrics(args as Map));
        case 'motion':
          onMotion?.call(args as bool);
      }
    });
  }

  static List<PickedFile> _files(Object? list) => [
    for (final f in list! as List)
      (path: (f as Map)['path'] as String, bookmark: f['bookmark'] as Uint8List?),
  ];

  static TitleBarMetrics _metrics(Map<Object?, Object?> m) =>
      (height: m['height']! as double, lights: m['lights']! as double);

  static Future<({String support, TitleBarMetrics titleBar, bool isMotionReduced})> start() async {
    final r = (await _map<Object?>('start'))!;
    return (
      support: r['support']! as String,
      titleBar: _metrics(r['titleBar']! as Map),
      isMotionReduced: r['isMotionReduced']! as bool,
    );
  }

  /// Reveals the window. Returns milliseconds from process start to the first
  /// frame being ready, and to it being on screen.
  static Future<({double ready, double shown})> firstFrame() async {
    final r = (await _map<double>('firstFrame'))!;
    return (ready: r['ready']!, shown: r['shown']!);
  }

  /// From now on files opened from outside go to [onOpenFiles].
  static Future<void> ready() => _invoke('ready');

  /// Empty when cancelled, or when the window already shows a panel.
  static Future<List<PickedFile>> chooseFiles({bool multiple = true, bool images = false}) async =>
      _files(
        await _invoke('chooseFiles', {'multiple': multiple, 'images': images}),
      );

  /// The names of the installed font families, sorted.
  static Future<List<String>> fontFamilies() async =>
      (await _invoke<List<Object?>>('fontFamilies'))?.cast<String>() ?? const [];

  /// Null when cancelled.
  static Future<PickedFile?> chooseFolder() => _picked('chooseFolder', const {});

  /// Watches the folder behind a bookmark instead of the one before, and keeps access
  /// to it. Null when it is gone.
  static Future<PickedFile?> watchFolder(Uint8List bookmark) =>
      _picked('watchFolder', {'bookmark': bookmark});
  static Future<void> unwatchFolder() => _invoke('unwatchFolder');

  /// A bookmark for a file the app has access to already.
  static Future<PickedFile?> describe(String path) => _picked('describe', {'path': path});

  static Future<PickedFile?> _picked(String method, Map<String, Object?> args) async {
    final r = await _invoke<Map<Object?, Object?>>(method, args);
    return r == null ? null : _files([r]).single;
  }

  /// Finds the file behind a bookmark and opens access to it until [release]. Null
  /// when it is gone. A bookmark in the result replaces the old one.
  static Future<PickedFile?> resolve(Uint8List bookmark) async {
    final r = await _invoke<Map<Object?, Object?>>('resolve', {'bookmark': bookmark});
    return r == null ? null : _files([r]).single;
  }

  static Future<void> release(String path) => _invoke('release', {'path': path});

  /// Moves the file behind a bookmark to the Trash, after asking for its folder if it
  /// must; [grants] are the folders allowed before, and a new one comes back to be kept.
  /// `status` is "done", "cancelled" or "failed", the last with a `reason`.
  static Future<({String status, String reason, Uint8List? grant})> trash(
    Uint8List bookmark,
    List<Uint8List> grants,
  ) async {
    final r = (await _invoke<Map<Object?, Object?>>('trash', {
      'bookmark': bookmark,
      'grants': grants,
    }))!;
    return (
      status: r['status']! as String,
      reason: r['reason'] as String? ?? '',
      grant: r['grant'] as Uint8List?,
    );
  }

  /// Moves the file behind a bookmark to [to], where nothing may be yet. It asks for the
  /// folder of the file if it must, as [trash] does. A file that was moved comes back
  /// with its new [PickedFile.bookmark].
  static Future<({String status, String reason, Uint8List? grant, Uint8List? bookmark})> move(
    Uint8List bookmark,
    String to,
    List<Uint8List> grants,
  ) async {
    final r = (await _invoke<Map<Object?, Object?>>('move', {
      'bookmark': bookmark,
      'to': to,
      'grants': grants,
    }))!;
    return (
      status: r['status']! as String,
      reason: r['reason'] as String? ?? '',
      grant: r['grant'] as Uint8List?,
      bookmark: r['bookmark'] as Uint8List?,
    );
  }

  /// Sees to it that folders can be made and renamed in [folder], asking the user to
  /// open it if it must. A new [grant] is to be kept with the others.
  static Future<({String status, String reason, Uint8List? grant})> allowWriting(
    String folder,
    List<Uint8List> grants,
  ) async {
    final r = (await _invoke<Map<Object?, Object?>>('allowWriting', {
      'path': folder,
      'grants': grants,
    }))!;
    return (
      status: r['status']! as String,
      reason: r['reason'] as String? ?? '',
      grant: r['grant'] as Uint8List?,
    );
  }

  static Future<void> openFolder(String path) =>
      _invoke('openFolder', {'path': path});

  static Future<void> revealInFinder(String path) =>
      _invoke('revealInFinder', {'path': path});

  /// Shows a context menu. `-` is a separator. Returns the chosen index.
  static Future<int?> popUpMenu(List<String> titles, Offset at, {List<int> checked = const []}) =>
      _invoke('popUpMenu', {
        'titles': titles,
        'checked': checked,
        'x': at.dx,
        'y': at.dy,
      });

  static Future<void> setMenuState({
    required List<String> enabled,
    required List<String> checked,
  }) => _invoke('menuState', {'enabled': enabled, 'checked': checked});

  /// Where the title bar has something to click. The rest moves the window.
  static Future<void> setTitleBarControls(List<(double, double)> spans) => _invoke(
    'titleBarControls',
    {'spans': [for (final (from, to) in spans) ...[from, to]]},
  );

  /// Seen behind the content while the window is being resized.
  static Future<void> setBackground(Color color) =>
      _invoke('background', {'color': color.toARGB32()});

  /// Theme of the menus, panels and window buttons: `light`, `dark` or `system`.
  static Future<void> setAppearance(String name) =>
      _invoke('appearance', {'name': name});

  static Future<void> closeWindow() => _invoke('closeWindow');

  /// Opens the system definition panel for [text] whose baseline starts at
  /// [baseline].
  static Future<void> showDefinition(String text, Offset baseline, double fontSize) {
    shownDefinitions.add(text);
    return _invoke('showDefinition', {
      'text': text,
      'x': baseline.dx,
      'baseline': baseline.dy,
      'size': fontSize,
    });
  }

  static Future<void> copy(String text) async {
    // The automatic run must leave the user's clipboard alone.
    if (copied case final list?) return list.add(text);
    await Clipboard.setData(ClipboardData(text: text));
  }

  /// Asks the user about a link before it goes to the browser.
  static void Function(String url)? confirmLink;

  /// A link of a book was clicked. A book may hide where it leads, so the address is
  /// shown first.
  static Future<void> openLink(String url) async {
    if (copied case final list?) return list.add(url);
    // Nothing else is opened, so there is nothing to ask about.
    final scheme = Uri.tryParse(url)?.scheme;
    if (const ['http', 'https', 'mailto'].contains(scheme)) confirmLink?.call(url);
  }

  /// Opens an address the user has seen in the browser or the mail app.
  static Future<void> openInBrowser(String url) =>
      _invoke('openLink', {'url': url});

  /// For the automatic run: gets copied text and opened links instead of the system.
  static List<String>? copied;

  /// For the automatic run.
  static final shownDefinitions = <String>[];

  /// Automatic run only, see DevTools.swift.
  static Future<T?> dev<T>(String method, [Map<String, Object?> args = const {}]) =>
      _invoke<T>('dev.$method', args);
}
