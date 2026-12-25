import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';

import 'rust/frb_generated.dart';

Future<void>? _loading;

/// Loads the Rust core once. Not needed for the first frame, so it runs after it.
Future<void> loadCore() => _loading ??= RustLib.init(
  externalLibrary: ExternalLibrary.open(_corePath()),
);

/// For tests, which load the core themselves: their program is not the app.
@visibleForTesting
void useLoadedCore() => _loading = Future.value();

/// Where the build puts the core. No path is taken from outside: a library is code.
String _corePath() {
  final folder = File(Platform.resolvedExecutable).parent;
  if (Platform.isWindows) return '${folder.path}\\landofbooks_core.dll';
  if (Platform.isLinux) return '${folder.path}/lib/liblandofbooks_core.so';
  return '${folder.parent.path}/Frameworks/liblandofbooks_core.dylib';
}
