import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../app/app_model.dart';
import '../app/book_menu.dart';
import '../app/group_actions.dart';
import '../app/groups.dart';
import '../reader/reader.dart' show foldText;
import '../ui/controls.dart';
import '../ui/tokens.dart';
import 'hidden_books.dart';

/// Every book ever opened, newest first within each group.
class Gallery extends StatelessWidget {
  const Gallery(this.app, {super.key});
  final AppModel app;

  static const _gap = 32.0;
  static const _textHeight = 62.0;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    if (app.entries.isEmpty && app.groups.isEmpty) return _Empty(app);
    return LayoutBuilder(
      builder: (context, box) {
        final (:count, :width, :side) = galleryColumns(box.maxWidth);
        final wanted = foldText(app.query.trim());
        // A search looks through all below the group on screen.
        final shown = [
          for (final e in app.entries)
            if (wanted.isEmpty
                ? e.folder == app.shelf
                : isInGroup(e.folder, app.shelf) &&
                      foldText('${e.title} ${e.book.author}').contains(wanted))
              e,
        ];
        final folders = wanted.isEmpty ? app.groupsIn(app.shelf) : const <String>[];
        final counts = <String, int>{};
        if (folders.isNotEmpty) {
          for (final e in app.entries) {
            for (var g = e.folder; g.isNotEmpty; g = parentOfGroup(g)) {
              counts[g] = (counts[g] ?? 0) + 1;
            }
          }
        }
        if (app.sortByTitle) {
          shown.sort((a, b) => foldText(a.title).compareTo(foldText(b.title)));
        }
        final started = <Entry>[], others = <Entry>[], finished = <Entry>[];
        for (final e in shown) {
          if (app.finishedLast && e.isFinished) {
            finished.add(e);
          } else if (app.startedFirst && e.isStarted && !e.isFinished) {
            started.add(e);
          } else {
            others.add(e);
          }
        }
        final groups = [
          for (final g in [started, others, finished])
            if (g.isNotEmpty) <Entry?>[...g],
        ];
        // The first place is for adding a book, but not among the results of a search.
        if (wanted.isEmpty) {
          if (groups.isEmpty) groups.add([]);
          groups.first.insert(0, null);
        }
        return CustomScrollView(
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(side, 24, side, 28),
              sliver: SliverToBoxAdapter(
                child: Row(
                  children: [
                    SizedBox(
                      width: math.min(280, width - 40),
                      child: Field(
                        hint: 'Search by title or author',
                        focus: app.searchFocus,
                        initial: app.query,
                        onTyping: app.setTyping,
                        onChanged: app.setQuery,
                      ),
                    ),
                    const SizedBox(width: 10),
                    TextButton('New Group', onTap: () => askNewGroup(app)),
                    const SizedBox(width: 6),
                    if (HiddenBooks.isNeeded(app))
                      TextButton('Hidden & Missing', onTap: () => unawaited(app.showHidden())),
                    const Spacer(),
                    IconButton(
                      Glyph.settings,
                      label: 'Settings',
                      selected: app.hasSettings,
                      onTap: () => app.run('settings'),
                    ),
                  ],
                ),
              ),
            ),
            if (app.shelf.isNotEmpty)
              SliverPadding(
                padding: EdgeInsets.fromLTRB(side, 0, side, 24),
                sliver: SliverToBoxAdapter(child: _Path(app)),
              ),
            if (folders.isNotEmpty) ...[
              BookGrid(
                count: count,
                side: side,
                length: folders.length,
                tile: (i) => GroupTile(
                  app,
                  folders[i],
                  counts[folders[i]] ?? 0,
                  key: ValueKey('group ${folders[i]}'),
                ),
              ),
              const SliverPadding(padding: EdgeInsets.only(bottom: 28)),
            ],
            if (groups.isEmpty && folders.isEmpty)
              SliverToBoxAdapter(
                child: Center(
                  child: Text('No books found', style: TextStyle(color: p.quiet)),
                ),
              ),
            for (final (n, group) in groups.indexed) ...[
              if (n > 0)
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(side, 40, side, 40),
                  sliver: SliverToBoxAdapter(
                    child: Container(height: 1, color: p.divider),
                  ),
                ),
              BookGrid(
                count: count,
                side: side,
                length: group.length,
                tile: (i) => switch (group[i]) {
                  final entry? => BookTile(app, entry, key: ValueKey(entry.id)),
                  null => _AddTile(app),
                },
              ),
            ],
            const SliverPadding(padding: EdgeInsets.only(bottom: 48)),
          ],
        );
      },
    );
  }
}

/// Whole columns of fixed width, centered as a block.
({int count, double width, double side}) galleryColumns(double room) {
  final count = ((room - 96 + Gallery._gap) / (Sizes.coverWidth + Gallery._gap)).floor().clamp(1, 12);
  final width = count * (Sizes.coverWidth + Gallery._gap) - Gallery._gap;
  return (count: count, width: width, side: (room - width) / 2);
}

class BookGrid extends StatelessWidget {
  const BookGrid({
    super.key,
    required this.count,
    required this.side,
    required this.length,
    required this.tile,
  });
  final int count;
  final double side;
  final int length;
  final Widget Function(int) tile;

  @override
  Widget build(BuildContext context) => SliverPadding(
    padding: EdgeInsets.symmetric(horizontal: side),
    sliver: SliverGrid.builder(
      itemCount: length,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: count,
        crossAxisSpacing: Gallery._gap,
        mainAxisSpacing: 28,
        mainAxisExtent: Sizes.coverWidth / Sizes.coverRatio + Gallery._textHeight,
      ),
      itemBuilder: (context, i) => tile(i),
    ),
  );
}

/// Where the gallery is: the top and the groups down to the one on screen.
class _Path extends StatelessWidget {
  const _Path(this.app);
  final AppModel app;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final path = <String>[];
    for (var g = app.shelf; g.isNotEmpty; g = parentOfGroup(g)) {
      path.insert(0, g);
    }
    Widget step(String label, String group, bool isHere) => Semantics(
      button: !isHere,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => app.openShelf(group),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: isHere ? p.ink : p.faint,
          ),
        ),
      ),
    );
    return Row(
      children: [
        IconButton(
          Glyph.back,
          label: 'Up one level',
          onTap: () => app.openShelf(parentOfGroup(app.shelf)),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              step('Library', '', false),
              for (final g in path) ...[
                Text('/', style: TextStyle(color: p.faint)),
                step(nameOfGroup(g), g, g == app.shelf),
              ],
            ],
          ),
        ),
        MenuButton(onOpen: (at) => showGroupMenu(app, app.shelf, at)),
      ],
    );
  }
}

/// A group among the books, the size of a cover.
class GroupTile extends StatelessWidget {
  const GroupTile(this.app, this.group, this.count, {super.key});
  final AppModel app;
  final String group;

  /// Books in it and below.
  final int count;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Semantics(
      button: true,
      label: 'Group ${nameOfGroup(group)}',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => app.openShelf(group),
        onSecondaryTapUp: (d) => showGroupMenu(app, group, d.globalPosition),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.bottomLeft,
                child: Hover(
                  builder: (context, over) => Container(
                    width: Sizes.coverWidth,
                    height: Sizes.coverWidth / Sizes.coverRatio,
                    decoration: BoxDecoration(
                      color: over
                          ? p.hover
                          : app.wallpaper.isOn
                          ? p.page.withValues(alpha: .6)
                          : p.ink.withValues(alpha: .04),
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: p.divider),
                    ),
                    child: Center(child: GlyphIcon(Glyph.folder, color: p.quiet, size: 40)),
                  ),
                ),
              ),
            ),
            SizedBox(
              height: Gallery._textHeight,
              child: Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      nameOfGroup(group),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, height: 1.25, color: p.ink),
                    ),
                    const SizedBox(height: 3),
                    SizedBox(
                      height: 18,
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              count == 1 ? '1 book' : '$count books',
                              style: TextStyle(fontSize: 11, color: p.faint),
                            ),
                          ),
                          MenuButton(onOpen: (at) => showGroupMenu(app, group, at)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// An empty frame where the next book will be.
class _AddTile extends StatelessWidget {
  const _AddTile(this.app);
  final AppModel app;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Semantics(
      button: true,
      label: 'Add a book',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.bottomLeft,
              child: Hover(
                builder: (context, over) => GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => app.chooseFiles(into: app.shelf),
                  child: CustomPaint(
                    painter: _Dashed(over ? p.faint : p.divider),
                    child: Container(
                      width: Sizes.coverWidth,
                      height: Sizes.coverWidth / Sizes.coverRatio,
                      // Over a wallpaper the frame needs a ground to be seen.
                      color: over
                          ? p.hover
                          : app.wallpaper.isOn
                          ? p.page.withValues(alpha: .6)
                          : null,
                      child: Center(
                        child: GlyphIcon(Glyph.plus, color: over ? p.quiet : p.faint.withValues(alpha: .6), size: 26),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          SizedBox(
            height: Gallery._textHeight,
            child: Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text('Add a book', style: TextStyle(fontSize: 12.5, color: p.faint)),
            ),
          ),
        ],
      ),
    );
  }
}

class _Dashed extends CustomPainter {
  const _Dashed(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final frame = Path()
      ..addRRect(RRect.fromRectAndRadius((Offset.zero & size).deflate(.75), const Radius.circular(4)));
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    for (final line in frame.computeMetrics()) {
      for (var x = 0.0; x < line.length; x += 11) {
        canvas.drawPath(line.extractPath(x, x + 6), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_Dashed old) => old.color != color;
}

class _Empty extends StatelessWidget {
  const _Empty(this.app);
  final AppModel app;

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          'No books yet',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        Text(
          'Open a book or a comic (PDF, EPUB, FB2, DjVu, MOBI, AZW3, CBZ, CBR), or drop it here.',
          style: TextStyle(color: Palette.of(context).quiet),
        ),
        const SizedBox(height: 20),
        TextButton('Open…', isMain: true, onTap: app.chooseFiles),
        if (HiddenBooks.isNeeded(app)) ...[
          const SizedBox(height: 8),
          TextButton('Hidden & Missing', onTap: () => unawaited(app.showHidden())),
        ],
      ],
    ),
  );
}

/// A book by its cover. With [actions] it is not opened by a click: they show over the
/// cover under the pointer, and take the place of the menu.
class BookTile extends StatelessWidget {
  const BookTile(this.app, this.entry, {super.key, this.actions});
  final AppModel app;
  final Entry entry;
  final List<(String, VoidCallback)>? actions;

  String get _state {
    if (entry.isMissing) return 'File not found';
    if (!entry.isStarted)
      return entry.book.author.isEmpty ? 'Not started' : entry.book.author;
    final percent = (entry.progress * 100).round();
    return entry.isFinished ? 'Finished' : '${percent.clamp(1, 99)}%';
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    Widget cover = Opacity(opacity: entry.isMissing ? .4 : 1, child: BookCover(app, entry));
    if (actions case final actions?) cover = _WithActions(actions, child: cover);
    return Semantics(
      button: actions == null,
      label: entry.title,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: actions == null ? () => app.openBook(entry) : null,
        onSecondaryTapUp: actions == null
            ? (d) => showBookMenu(app, entry, d.globalPosition)
            : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.bottomLeft,
                child: cover,
              ),
            ),
            SizedBox(
              height: Gallery._textHeight,
              child: Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.25,
                        color: p.ink,
                      ),
                    ),
                    const SizedBox(height: 3),
                    SizedBox(
                      height: 18,
                      child: Row(
                        children: [
                          Expanded(
                            child: Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    _state,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: p.faint,
                                    ),
                                  ),
                                ),
                                if (entry.isStarted && !entry.isMissing) ...[
                                  const SizedBox(width: 8),
                                  _ProgressBar(entry.progress),
                                ],
                              ],
                            ),
                          ),
                          if (actions == null)
                            MenuButton(
                              onOpen: (at) => showBookMenu(app, entry, at),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Buttons over a cover, while the pointer is on it.
class _WithActions extends StatelessWidget {
  const _WithActions(this.actions, {required this.child});
  final List<(String, VoidCallback)> actions;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Hover(
      cursor: SystemMouseCursors.basic,
      builder: (context, over) => Stack(
        children: [
          child,
          // Kept in the tree, so that VoiceOver finds them.
          Positioned.fill(
            child: IgnorePointer(
              ignoring: !over,
              child: Opacity(
                opacity: over ? 1 : 0,
                alwaysIncludeSemantics: true,
                child: DecoratedBox(
                  decoration: BoxDecoration(color: p.veil, borderRadius: BorderRadius.circular(4)),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (final (label, run) in actions)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: p.page,
                              borderRadius: BorderRadius.circular(Sizes.radius),
                            ),
                            child: TextButton(label, onTap: run),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProgressBar extends StatelessWidget {
  const _ProgressBar(this.progress);
  final double progress;

  static const _width = 56.0, _height = 3.0;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    Widget bar(double width, Color color) => Container(
      width: width,
      height: _height,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(_height / 2),
      ),
    );
    return Stack(
      children: [
        bar(_width, p.barTrack),
        // At least a dot, so that a book just begun shows it too.
        bar((_width * progress).clamp(_height, _width), p.barFill),
      ],
    );
  }
}

/// The picture of a book, or a cover drawn with its title.
class BookCover extends StatelessWidget {
  const BookCover(this.app, this.entry, {super.key});
  final AppModel app;
  final Entry entry;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final radius = BorderRadius.circular(4);
    return Hover(
      builder: (context, over) => AnimatedContainer(
        duration: Motion.quick,
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: [
            BoxShadow(
              color: p.shadow,
              blurRadius: over ? 14 : 6,
              offset: Offset(0, over ? 5 : 2),
            ),
          ],
        ),
        foregroundDecoration: BoxDecoration(
          borderRadius: radius,
          border: Border.all(color: p.coverEdge, width: .5),
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: entry.hasPicture && entry.coverColor == 0
              ? Stack(
                  children: [
                    // No set width: the frame takes the shape of the picture, so that a
                    // narrow one has no empty strips at its sides.
                    ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: Sizes.coverWidth,
                        maxHeight: Sizes.coverWidth / Sizes.coverRatio,
                      ),
                      child: Image(
                        key: ValueKey(entry.coverVersion),
                        image: coverImage(app, entry),
                        filterQuality: FilterQuality.medium,
                        gaplessPlayback: true,
                        errorBuilder: (_, _, _) => _Lettered(entry, app.showsFormat),
                      ),
                    ),
                    if (app.showsFormat && entry.book.format.isNotEmpty)
                      Positioned(
                        left: 8,
                        bottom: 8,
                        // Readable on a picture of any color.
                        child: FormatPill(
                          entry.book.format,
                          color: CoverColors.ink,
                          fill: const Color(0x99000000),
                        ),
                      ),
                  ],
                )
              : _Lettered(entry, app.showsFormat),
        ),
      ),
    );
  }
}

ImageProvider coverImage(AppModel app, Entry entry) =>
    FileImage(File(app.coverPath(entry)));

/// Loads the first covers before the window shows, so that they do not pop in.
Future<void> warmUpCovers(AppModel app, {int count = 24}) async {
  final first = app.entries
      .where((e) => e.hasPicture && e.coverColor == 0)
      .take(count);
  await Future.wait([for (final e in first) _load(coverImage(app, e))]);
}

Future<void> _load(ImageProvider provider) {
  final loaded = Completer<void>();
  provider
      .resolve(ImageConfiguration.empty)
      .addListener(
        ImageStreamListener(
          (_, _) => loaded.isCompleted ? null : loaded.complete(),
          onError: (_, _) => loaded.isCompleted ? null : loaded.complete(),
        ),
      );
  return loaded.future;
}

/// The cover the app draws.
class _Lettered extends StatelessWidget {
  const _Lettered(this.entry, this.isPill);
  final Entry entry;

  /// The type of the file is framed, as on the covers with pictures.
  final bool isPill;

  @override
  Widget build(BuildContext context) {
    final author = entry.book.author;
    return Container(
      width: Sizes.coverWidth,
      height: Sizes.coverWidth / Sizes.coverRatio,
      color: CoverColors.of(entry.coverColor, entry.id),
      padding: const EdgeInsets.fromLTRB(14, 18, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(width: 28, height: 2, color: CoverColors.faint),
          const SizedBox(height: 12),
          Expanded(
            child: Text(
              entry.title,
              maxLines: 6,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontFamily: 'Charter',
                fontSize: 16,
                height: 1.25,
                color: CoverColors.ink,
              ),
            ),
          ),
          if (author.isNotEmpty) ...[
            Text(
              author,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, color: CoverColors.ink),
            ),
            const SizedBox(height: 4),
          ],
          if (isPill && entry.book.format.isNotEmpty)
            FormatPill(entry.book.format, color: CoverColors.faint)
          else
            Text(
              entry.book.format.toUpperCase(),
              style: const TextStyle(
                fontSize: 10,
                letterSpacing: .5,
                color: CoverColors.faint,
              ),
            ),
        ],
      ),
    );
  }
}
