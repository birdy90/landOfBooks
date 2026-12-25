import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show AppExitType;

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'native.dart';

/// A context menu that waits for a choice.
typedef PopUp = ({List<String> titles, List<int> checked, Offset at, Completer<int?> chosen});

/// What `MainFlutterWindow` and its helpers do on macOS, for Linux and Windows. A
/// "bookmark" here is the path of the file: there is no sandbox to keep access through.
class Desktop {
  static const _window = MethodChannel('landofbooks/window');
  static const _books = [
    'pdf', 'epub', 'fb2', 'djvu', 'djv', 'zip', 'mobi', //
    'azw3', 'azw', 'cbz', 'cbr', 'txt', 'rtf', 'doc',
  ];
  static const _images = ['jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp'];

  /// The context menu on screen, see `DesktopLayer`.
  final menu = ValueNotifier<PopUp?>(null);

  /// Files that arrived before the app could take them.
  final _waiting = <String>[];
  bool _isReady = false;
  Set<String> _enabled = {};
  /// By folder.
  final _watches = <String, StreamSubscription<FileSystemEvent>>{};
  Timer? _changed;

  String get _support {
    final env = Platform.environment;
    if (Platform.isWindows) return '${env['APPDATA']}\\LandOfBooks';
    final data = env['XDG_DATA_HOME'];
    final base = data != null && data.startsWith('/') ? data : '${env['HOME']}/.local/share';
    return '$base/landofbooks';
  }

  void listen() {
    _window.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'drop':
          Native.onDropHover?.call(false);
          _open([for (final path in call.arguments as List) path as String]);
        case 'dropHover':
          Native.onDropHover?.call(call.arguments as bool);
      }
    });
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  /// Gives the files of this launch to a copy that runs already, and says whether there
  /// is one. Otherwise keeps them, and waits for the files of later launches.
  ///
  /// The copies talk over the loopback address. The port and a random word, which a
  /// message must begin with, are in the app's own folder.
  Future<bool> handOver(List<String> args) async {
    final files = [
      for (final a in args)
        if (!a.startsWith('--') && File(a).existsSync()) File(a).absolute.path,
    ];
    _waiting.addAll(files);
    // Checks with their own library run beside the user's copy.
    if (args.any((a) => a.startsWith('--library='))) return false;
    await Directory(_support).create(recursive: true);
    final note = File('$_support${Platform.pathSeparator}running');
    try {
      final [port, word] = (await note.readAsString()).split('\n');
      final socket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        int.parse(port),
        timeout: const Duration(seconds: 1),
      );
      socket.write(jsonEncode({'word': word, 'files': files}));
      await socket.flush();
      // Another program may have the port by now: only the app answers.
      final answer = await utf8.decoder.bind(socket).join().timeout(const Duration(seconds: 2));
      socket.destroy();
      if (answer == word) return true;
    } catch (_) {
      // No note, or the copy that wrote it is gone.
    }
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final random = math.Random.secure();
    final word = base64Encode([for (var i = 0; i < 24; i++) random.nextInt(256)]);
    await note.writeAsString('${server.port}\n$word');
    server.listen((client) async {
      try {
        final bytes = <int>[];
        await for (final part in client.timeout(const Duration(seconds: 2))) {
          bytes.addAll(part);
          if (bytes.length > 1 << 20) break;
          // The sender waits for the answer, so the end of the message is its last brace.
          if (bytes.isNotEmpty && bytes.last == 0x7D) break;
        }
        final message = jsonDecode(utf8.decode(bytes)) as Map;
        if (message['word'] == word) {
          client.write(word);
          await client.flush();
          await _window.invokeMethod('focus');
          _open([for (final f in message['files'] as List) f as String]);
        }
      } catch (_) {
        // Not ours.
      } finally {
        client.destroy();
      }
    });
    return false;
  }

  void _open(List<String> paths) {
    if (!_isReady) {
      _waiting.addAll(paths);
    } else if (paths.isNotEmpty) {
      Native.onOpenFiles?.call([for (final p in paths) (path: p, bookmark: _bookmark(p))]);
    }
  }

  static Uint8List _bookmark(String path) => utf8.encode(path);
  static String _path(Object? bookmark) => utf8.decode(bookmark! as Uint8List);

  static Map<String, Object> _file(String path) => {'path': path, 'bookmark': _bookmark(path)};

  static bool _isThere(String path) =>
      FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound;

  /// The calls of [Native], with the arguments and answers of the macOS side.
  Future<Object?> handle(String method, Object? args) async {
    final map = args is Map ? args : const {};
    switch (method) {
      case 'start':
        await Directory(_support).create(recursive: true);
        return <Object?, Object?>{
          'support': _support,
          // The system draws the title bar; the tabs are a row below it.
          'titleBar': {'height': 38.0, 'lights': 0.0},
          'isMotionReduced': WidgetsBinding
              .instance
              .platformDispatcher
              .accessibilityFeatures
              .disableAnimations,
        };
      case 'firstFrame':
        return <Object?, Object?>{'ready': 0.0, 'shown': 0.0};
      case 'ready':
        _isReady = true;
        final files = [..._waiting];
        _waiting.clear();
        _open(files);
      case 'chooseFiles':
        final types = [
          XTypeGroup(
            label: map['images'] == true ? 'Pictures' : 'Books',
            extensions: map['images'] == true ? _images : _books,
          ),
        ];
        final selector = FileSelectorPlatform.instance;
        final files = map['multiple'] == true
            ? await selector.openFiles(acceptedTypeGroups: types)
            : [?await selector.openFile(acceptedTypeGroups: types)];
        return [for (final f in files) _file(f.path)];
      case 'chooseFolder':
        final folder = (await FileSelectorPlatform.instance.getDirectoryPathWithOptions(
          const FileDialogOptions(),
        ));
        return folder == null ? null : _file(folder);
      case 'watchFolder':
        return _watchFolder(_path(map['bookmark']));
      case 'unwatchFolder':
        _unwatch();
      case 'describe':
        final path = map['path'] as String;
        return _isThere(path) ? _file(path) : null;
      case 'resolve':
        final path = _path(map['bookmark']);
        return _isThere(path) ? <Object?, Object?>{'path': path} : null;
      case 'trash':
        return _trash(_path(map['bookmark']));
      case 'allowWriting':
        // There is no sandbox to ask.
        return {'status': 'done'};
      case 'move':
        return _move(_path(map['bookmark']), map['to'] as String);
      case 'fontFamilies':
        return _fontFamilies();
      case 'openFolder':
        await _show(map['path'] as String);
      case 'revealInFinder':
        final path = map['path'] as String;
        if (Platform.isWindows) {
          await Process.start('explorer.exe', ['/select,', path]);
        } else {
          await _show(File(path).parent.path);
        }
      case 'openLink':
        final url = Uri.tryParse(map['url'] as String);
        if (url != null && const ['http', 'https', 'mailto'].contains(url.scheme)) {
          if (Platform.isWindows) {
            await Process.start('rundll32', ['url.dll,FileProtocolHandler', '$url']);
          } else {
            await _show('$url');
          }
        }
      case 'popUpMenu':
        menu.value?.chosen.complete(null);
        final chosen = Completer<int?>();
        menu.value = (
          titles: (map['titles'] as List).cast<String>(),
          checked: (map['checked'] as List).cast<int>(),
          at: Offset(map['x'] as double, map['y'] as double),
          chosen: chosen,
        );
        return chosen.future;
      case 'menuState':
        _enabled = (map['enabled'] as List).cast<String>().toSet();
      case 'closeWindow':
        await ServicesBinding.instance.exitApplication(AppExitType.cancelable);
    }
    // The rest is for AppKit: the title bar, the window's color and theme, Look Up.
    return null;
  }

  /// Closes the context menu.
  void choose(int? index) {
    menu.value?.chosen.complete(index);
    menu.value = null;
  }

  /// The shortcuts of the macOS menu bar, with Ctrl for Command.
  bool _onKey(KeyEvent e) {
    if (e is! KeyDownEvent) return false;
    final key = e.logicalKey, keys = HardwareKeyboard.instance;
    if (key == LogicalKeyboardKey.f11) {
      unawaited(_window.invokeMethod('fullScreen'));
      return true;
    }
    if (!keys.isControlPressed || keys.isAltPressed) return false;
    final shift = keys.isShiftPressed;
    if (key == LogicalKeyboardKey.keyQ) {
      unawaited(handle('closeWindow', null));
      return true;
    }
    final digit = int.tryParse(key.keyLabel);
    final command = switch (key) {
      LogicalKeyboardKey.keyO => 'open',
      LogicalKeyboardKey.keyW => 'closeTab',
      LogicalKeyboardKey.comma => 'settings',
      LogicalKeyboardKey.keyC => 'copy',
      LogicalKeyboardKey.keyF => 'find',
      LogicalKeyboardKey.equal || LogicalKeyboardKey.add || LogicalKeyboardKey.numpadAdd => 'zoomIn',
      LogicalKeyboardKey.minus || LogicalKeyboardKey.numpadSubtract => 'zoomOut',
      LogicalKeyboardKey.digit0 => 'zoomReset',
      LogicalKeyboardKey.bracketLeft => 'goBack',
      LogicalKeyboardKey.keyD => 'bookmark',
      LogicalKeyboardKey.keyN when shift => 'addNote',
      LogicalKeyboardKey.keyS when shift => 'contents',
      LogicalKeyboardKey.tab => shift ? 'previousTab' : 'nextTab',
      _ when digit != null && digit > 0 => 'tab$digit',
      _ => null,
    };
    if (command == null || !_enabled.contains(command)) return false;
    Native.onCommand?.call(command);
    return true;
  }

  static Future<void> _show(String what) async {
    try {
      await Process.start(Platform.isWindows ? 'explorer.exe' : 'xdg-open', [what]);
    } on ProcessException catch (e) {
      debugPrint('$what: $e');
    }
  }

  /// Runs PowerShell with [value] in `$env:LANDOFBOOKS_VALUE`, never inside the script.
  static Future<ProcessResult> _powershell(String script, [String value = '']) => Process.run(
    'powershell.exe',
    [
      '-NoProfile',
      '-NonInteractive',
      '-Command',
      "\$ErrorActionPreference = 'Stop'; "
          '[Console]::OutputEncoding = [Text.Encoding]::UTF8; $script',
    ],
    environment: {'LANDOFBOOKS_VALUE': value},
    stdoutEncoding: utf8,
    stderrEncoding: utf8,
  );

  static Future<Map<Object?, Object?>> _trash(String path) async {
    String? reason;
    try {
      final result = Platform.isWindows
          ? await _powershell(
              'Add-Type -AssemblyName Microsoft.VisualBasic; '
              '[Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile('
              "\$env:LANDOFBOOKS_VALUE, 'OnlyErrorDialogs', 'SendToRecycleBin')",
              path,
            )
          : await Process.run('gio', ['trash', '--', path]);
      if (result.exitCode != 0) reason = '${result.stderr}'.trim();
    } on ProcessException catch (e) {
      reason = e.message;
    }
    return reason == null
        ? {'status': 'done'}
        : {'status': 'failed', 'reason': reason};
  }

  /// A rename, or across disks a copy that replaces the file once it is whole. Nothing
  /// that is there already is written over.
  static Future<Map<Object?, Object?>> _move(String from, String to) async {
    Map<Object?, Object?> failed(String reason) => {'status': 'failed', 'reason': reason};
    if (_isThere(to)) return failed('There is a file of that name already.');
    final source = File(from);
    try {
      try {
        await source.rename(to);
      } on FileSystemException {
        // Hidden, so that the watched folder does not take it for a book yet.
        final target = File(to);
        final part = File('${target.parent.path}${Platform.pathSeparator}.moving');
        try {
          final modified = await source.lastModified();
          await source.copy(part.path);
          if (await part.length() != await source.length()) {
            return failed('The copy is not whole.');
          }
          await part.setLastModified(modified);
          await part.rename(to);
        } finally {
          if (await part.exists()) await part.delete();
        }
        try {
          await source.delete();
        } on FileSystemException {
          // Two copies of one book are worse than the move not done.
          await target.delete();
          rethrow;
        }
      }
    } on FileSystemException catch (e) {
      return failed(e.osError?.message ?? e.message);
    }
    return {'status': 'done', 'bookmark': _bookmark(to)};
  }

  static Future<List<String>> _fontFamilies() async {
    try {
      final result = Platform.isWindows
          ? await _powershell(
              'Add-Type -AssemblyName System.Drawing; '
              '(New-Object System.Drawing.Text.InstalledFontCollection).Families.Name',
            )
          : await Process.run('fc-list', ['--format=%{family[0]}\\n'], stdoutEncoding: utf8);
      final names = {
        for (final line in const LineSplitter().convert('${result.stdout}'))
          if (line.trim().isNotEmpty) line.trim(),
      };
      return names.toList()..sort();
    } on ProcessException {
      return const [];
    }
  }

  Map<Object?, Object?>? _watchFolder(String path) {
    _unwatch();
    final folder = Directory(path);
    if (!folder.existsSync()) return null;
    void changed(Object _) {
      // Two seconds gather the events of a file that is still being copied.
      _changed?.cancel();
      _changed = Timer(const Duration(seconds: 2), () => Native.onFolderChanged?.call());
    }

    if (Platform.isWindows) {
      _watches[path] = folder.watch(recursive: true).listen(changed, onError: (_) {});
    } else {
      // Linux watches one folder at a time.
      void watch(Directory dir, int depth) {
        if (_watches.containsKey(dir.path) || _watches.length >= 1000) return;
        _watches[dir.path] = dir.watch().listen((event) {
          if (event.isDirectory && event is! FileSystemDeleteEvent && depth < 8) {
            final path = event is FileSystemMoveEvent ? event.destination : event.path;
            if (path != null) watch(Directory(path), depth + 1);
          }
          // A folder that left may come back under its old name, to be watched anew.
          if (event is FileSystemDeleteEvent || event is FileSystemMoveEvent) {
            _forget(event.path);
          }
          changed(event);
        }, onError: (_) {});
        try {
          for (final e in dir.listSync(followLinks: false)) {
            if (e is Directory && depth < 8) watch(e, depth + 1);
          }
        } on FileSystemException {
          // A folder that cannot be read has nothing to watch.
        }
      }

      watch(folder, 0);
    }
    return {'path': path};
  }

  void _forget(String path) {
    final gone = [
      for (final p in _watches.keys)
        if (p == path || p.startsWith('$path/')) p,
    ];
    for (final p in gone) {
      unawaited(_watches.remove(p)!.cancel());
    }
  }

  void _unwatch() {
    _changed?.cancel();
    for (final watch in _watches.values) {
      unawaited(watch.cancel());
    }
    _watches.clear();
  }
}
