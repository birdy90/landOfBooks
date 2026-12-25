import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/widgets.dart';

import 'app/app_model.dart';
import 'app/shell.dart';
import 'core/native.dart';
import 'dev/auto_run.dart';
import 'gallery/gallery.dart';

/// How long an empty window is worse than an unfinished one.
const _patience = Duration(milliseconds: 700);

/// Launch arguments, for measurements and checks only:
///   --library=NAME      use a separate library, not the user's
///   --measure-startup   write the launch time to startup.csv and quit
///   --auto [part...]    go through the app by itself, write a report and quit;
///                       not in a release build
Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  Native.listen();
  // Linux and Windows start a new process for each file that is opened.
  if (Native.desktop case final desktop?) {
    if (await desktop.handOver(args)) exit(0);
  }
  final library = args
      .where((a) => a.startsWith('--library='))
      .map((a) => a.substring('--library='.length))
      .firstOrNull;

  AppModel? app;
  String? error;
  final clock = Stopwatch()..start();
  try {
    app = await AppModel.load(library: library ?? '');
    // Go straight to the last book, or to the gallery with its covers.
    await app.restoreLast().timeout(_patience, onTimeout: () {});
    if (app.active == null) {
      await warmUpCovers(app).timeout(const Duration(milliseconds: 150), onTimeout: () {});
    }
  } catch (e) {
    error = 'The library did not open. ${messageOf(e)}';
  }
  final loaded = clock.elapsedMicroseconds / 1000;
  final binding = WidgetsBinding.instance;
  // Lay everything out, but show nothing until the page is there.
  final book = app?.active?.reader;
  var isLate = false;
  if (book != null) binding.deferFirstFrame();
  runApp(LandOfBooksApp(app, error: error));
  if (book != null) {
    isLate = await book.ready.then((_) => false).timeout(_patience, onTimeout: () => true);
    binding.allowFirstFrame();
  }
  // Being a constant, this leaves the automatic run out of a release build.
  final isAuto = !kReleaseMode && app != null && args.contains('--auto');
  if (isAuto) {
    AutoRun.launch = 'open ${loaded.round()} ms, page ${clock.elapsedMilliseconds} ms';
  }
  if (isAuto && await AutoRun.isHidden()) return AutoRun(app, args.toSet()).runHidden();

  await binding.waitUntilFirstFrameRasterized;
  final launch = await Native.firstFrame();
  if (args.contains('--measure-startup')) {
    final screen = book == null ? 0 : (isLate ? 2 : 1);
    final times = [launch.ready, launch.shown, loaded, screen].map((t) => t.toStringAsFixed(1));
    await File('${app!.folder}/startup.csv')
        .writeAsString('${times.join(',')}\n', mode: FileMode.append);
    exit(0);
  }
  await app?.start();
  if (isAuto) {
    await AutoRun(app, args.toSet()).run();
    exit(0);
  }
}
