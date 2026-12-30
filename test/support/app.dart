/// A real [AppModel] over a real library and real files, in a folder of its own. What
/// AppKit does is done by the stand-in of Linux and Windows.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:landofbooks/app/app_model.dart';
import 'package:landofbooks/core/core.dart';
import 'package:landofbooks/core/desktop.dart';
import 'package:landofbooks/core/native.dart';
import 'package:landofbooks/core/rust/frb_generated.dart';

/// `cargo build --release` makes it, see README.
final _core = () {
  final name = Platform.isWindows
      ? 'landofbooks_core.dll'
      : Platform.isMacOS
      ? 'liblandofbooks_core.dylib'
      : 'liblandofbooks_core.so';
  return '${Directory.current.path}/rust/target/release/$name';
}();

bool _isLoaded = false;

Future<void> loadTestCore() async {
  if (_isLoaded) return;
  _isLoaded = true;
  await RustLib.init(externalLibrary: ExternalLibrary.open(_core));
  useLoadedCore();
}

/// The folders and the system of one test.
class Sandbox {
  Sandbox._(this.root);

  final Directory root;
  String get support => at('support');

  /// The books folder of the settings.
  String get books => at('books');

  /// Where files from elsewhere lie.
  String get away => at('away');

  /// A path below the test's folder, written as the system writes its paths.
  String at(String path) => '${root.path}/$path'.replaceAll('/', Platform.pathSeparator);

  /// What to choose in the next context menus, by their titles.
  final picks = <String>[];

  /// The titles of the last context menu.
  List<String> menu = [];

  /// Calls of the system that the user says no to.
  final refused = <String>{};

  /// Calls of the system that fail the next time.
  final failing = <String>{};

  static Future<Sandbox> make() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadTestCore();
    // Real paths: the temporary folder of macOS is behind a link.
    final temp = await Directory.systemTemp.createTemp('landofbooks-test-');
    final box = Sandbox._(Directory(await temp.resolveSymbolicLinks()));
    for (final folder in [box.support, box.books, box.away]) {
      await Directory(folder).create();
    }
    // On Linux and Windows the calls would go past the channel.
    Native.desktop = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('landofbooks/native'),
      box._handle,
    );
    return box;
  }

  final _desktop = Desktop();

  Future<Object?> _handle(MethodCall call) async {
    final args = call.arguments;
    if (refused.contains(call.method)) return {'status': 'cancelled'};
    if (failing.remove(call.method)) throw PlatformException(code: call.method);
    switch (call.method) {
      case 'start':
        return {
          'support': support,
          'titleBar': {'height': 38.0, 'lights': 70.0},
          'isMotionReduced': true,
        };
      case 'watchFolder':
        // Without watching: a test looks through the folder when it wants to.
        final path = utf8.decode((args as Map)['bookmark'] as Uint8List);
        return Directory(path).existsSync() ? {'path': path} : null;
      case 'popUpMenu':
        menu = ((args as Map)['titles'] as List).cast<String>();
        if (picks.isEmpty) return null;
        final at = menu.indexOf(picks.removeAt(0));
        return at < 0 ? null : at;
      case 'menuState' || 'ready' || 'titleBarControls' || 'background' || 'appearance':
        return null;
      default:
        return _desktop.handle(call.method, args);
    }
  }

  Future<void> remove() async {
    try {
      await root.delete(recursive: true);
    } on FileSystemException {
      // Windows does not delete what is open, and the library stays open to the end.
      if (!Platform.isWindows) rethrow;
    }
  }

  /// A book that is like no other.
  Future<String> book(String path, {String? text}) async {
    final file = File(at(path));
    await file.parent.create(recursive: true);
    await file.writeAsString(text ?? 'The text of $path.\n\nAnd more of it.');
    return file.path;
  }

  /// A comic of a few pages, unlike any other. Debug builds cannot lay out flowing text,
  /// so books that are shown in a test are made of pictures.
  Future<String> comic(String path, {int pages = 6}) async {
    final picture = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
    );
    final file = File(at(path));
    await file.parent.create(recursive: true);
    await file.writeAsBytes(
      _zip({
        for (var i = 0; i < pages; i++) '$i.png': picture,
        'name.txt': utf8.encode(path),
      }),
    );
    return file.path;
  }

  bool has(String path) => File('${root.path}/$path').existsSync();
  bool hasFolder(String path) => Directory('${root.path}/$path').existsSync();

  static PickedFile picked(String path) =>
      (path: path, bookmark: utf8.encode(path));

  /// Starts the app as `main` does.
  Future<AppModel> app({bool withFolder = false}) async {
    final app = await AppModel.load();
    await app.start();
    if (withFolder && !app.hasBooksFolder) {
      await app.useBooksFolder(picked(books).bookmark!);
    }
    return app;
  }
}

/// A zip archive with its files as they are.
Uint8List _zip(Map<String, List<int>> files) {
  int crc(List<int> bytes) {
    var c = 0xFFFFFFFF;
    for (final b in bytes) {
      c ^= b;
      for (var k = 0; k < 8; k++) {
        c = c & 1 != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
      }
    }
    return c ^ 0xFFFFFFFF;
  }

  List<int> two(int v) => [v & 255, v >> 8 & 255];
  List<int> four(int v) => [...two(v & 0xFFFF), ...two(v >> 16)];
  final body = <int>[], index = <int>[];
  for (final MapEntry(key: name, value: bytes) in files.entries) {
    final at = body.length, n = utf8.encode(name);
    // Version, flags, stored, time, date, sum, sizes, name, extra.
    final head = [
      ...two(20), ...two(0), ...two(0), ...two(0), ...two(33), //
      ...four(crc(bytes)), ...four(bytes.length), ...four(bytes.length), ...two(n.length), ...two(0),
    ];
    body.addAll([...four(0x04034b50), ...head, ...n, ...bytes]);
    index.addAll([
      ...four(0x02014b50), ...two(20), ...head, ...two(0), ...two(0), ...two(0), ...four(0), //
      ...four(at), ...n,
    ]);
  }
  return Uint8List.fromList([
    ...body,
    ...index,
    ...four(0x06054b50), ...two(0), ...two(0), ...two(files.length), ...two(files.length), //
    ...four(index.length), ...four(body.length), ...two(0),
  ]);
}

/// Stands in for the screen: what waits for the next frame gets one.
Timer drawFrames() => Timer.periodic(const Duration(milliseconds: 5), (_) {
  final binding = SchedulerBinding.instance;
  if (binding.schedulerPhase != SchedulerPhase.idle) return;
  binding
    ..handleBeginFrame(Duration.zero)
    ..handleDrawFrame();
});

/// An [Entry] by the name of its file.
extension Books on AppModel {
  Entry named(String name) =>
      [...entries, ...hidden].singleWhere((e) => e.path.split(Platform.pathSeparator).last == name);
}

