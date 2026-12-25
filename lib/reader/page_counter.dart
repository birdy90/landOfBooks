import 'dart:async';
import 'dart:convert';

import '../core/rust/book.dart' show Chapter;
import '../core/rust/epub.dart' show TocItem;
import 'flow_builder.dart';
import 'flow_layout.dart';

/// Where counts are kept between launches, by text setup.
typedef CountStore = ({
  Future<String?> Function(String setup) load,
  Future<void> Function(String setup, String pages) save,
});

/// Counts the pages of a whole book for one text setup. Text can only be laid out on the
/// thread that draws, so the work is cut into slices much shorter than a frame.
class PageCounter {
  PageCounter({
    required this.store,
    required this.setup,
    required this.style,
    required this.toc,
    required int chapters,
    required this.load,
    required this.isBusy,
    required this.onProgress,
  }) : pages = List.filled(chapters, null),
       tocPages = List.filled(toc.length, null);

  final CountStore store;
  final String setup;
  final FlowStyle style;
  final List<TocItem> toc;
  final Future<Chapter> Function(int index) load;

  /// The user is doing something, so wait.
  final bool Function() isBusy;
  final void Function() onProgress;

  /// Pages in each chapter. Null until counted.
  final List<int?> pages;

  /// For each heading, its page inside its chapter.
  final List<int?> tocPages;

  bool _isCancelled = false;
  bool _isChanged = false;

  /// Until the saved counts are read, saving would replace them with fewer.
  bool _isLoaded = false;

  bool get isDone => pages.every((p) => p != null);

  void cancel() {
    if (_isCancelled) return;
    _isCancelled = true;
    _save();
  }

  void put(int chapter, FlowLayout layout) {
    if (pages[chapter] == layout.pages.length) return;
    pages[chapter] = layout.pages.length;
    for (final (i, t) in toc.indexed) {
      if (t.chapter == chapter) tocPages[i] = layout.pageOf(t.fragment);
    }
    _isChanged = true;
  }

  Future<void> run() async {
    if (await store.load(setup) case final saved? when !_isCancelled) {
      final json = jsonDecode(saved) as Map<String, Object?>;
      final p = json['pages']! as List<Object?>, t = json['toc']! as List<Object?>;
      if (p.length == pages.length && t.length == tocPages.length) {
        for (final (i, v) in p.indexed) {
          pages[i] ??= v as int?;
        }
        for (final (i, v) in t.indexed) {
          tocPages[i] ??= v as int?;
        }
        onProgress();
      }
    }
    if (_isCancelled) return;
    _isLoaded = true;
    final shown = Stopwatch()..start();
    for (var c = 0; c < pages.length; c++) {
      if (pages[c] != null) continue;
      if (_isCancelled) return;
      try {
        final layout = await layGently(await load(c), style, () => _isCancelled, isBusy: isBusy);
        if (layout == null) return;
        put(c, layout);
        layout.dispose();
      } catch (_) {
        pages[c] = 1;
      }
      if (shown.elapsedMilliseconds > 500) {
        onProgress();
        shown.reset();
      }
    }
    if (_isCancelled) return;
    _save();
    onProgress();
  }

  void _save() {
    if (!_isChanged || !_isLoaded) return;
    _isChanged = false;
    unawaited(store.save(setup, jsonEncode({'pages': pages, 'toc': tocPages})));
  }
}

/// Lays out a chapter in slices much shorter than a frame. Null when cancelled on the way.
Future<FlowLayout?> layGently(
  Chapter chapter,
  FlowStyle style,
  bool Function() isCancelled, {
  bool Function()? isBusy,
}) async {
  const slice = 3500; // microseconds
  const rest = Duration(milliseconds: 9);
  final builder = FlowBuilder(style, chapter);
  final clock = Stopwatch()..start();
  for (final b in chapter.blocks) {
    builder.add(b);
    builder.blocks.lastOrNull?.lines;
    if (clock.elapsedMicroseconds < slice) continue;
    do {
      await Future<void>.delayed(rest);
    } while ((isBusy?.call() ?? false) && !isCancelled());
    if (isCancelled()) {
      for (final b in builder.blocks) {
        b.dispose();
      }
      return null;
    }
    clock.reset();
  }
  await Future<void>.delayed(rest);
  return builder.finish();
}
