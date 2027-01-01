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
import 'drag.dart';
import 'hidden_books.dart';
import 'picking.dart';
import 'progress_drop.dart';

part 'group_tile.dart';

/// Every book ever opened, newest first within each group.
class Gallery extends StatelessWidget {
  const Gallery(this.app, {super.key});
  final AppModel app;

  static const _gap = 32.0;
  static const _textHeight = 62.0;

  /// The room below a cover, which grows with the text size of the system.
  static double _below(BuildContext context) => MediaQuery.textScalerOf(context).scale(_textHeight);

  /// Of the row with the state of a book.
  static double _line(BuildContext context) => MediaQuery.textScalerOf(context).scale(18);

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    if (app.entries.isEmpty && app.groups.isEmpty) return _Empty(app);
    return LayoutBuilder(
      builder: (context, box) {
        final (:count, :width, :side) = galleryColumns(box.maxWidth, app.galleryScale);
        final wanted = foldText(app.query.trim());
        // A search looks through all below the group on screen.
        final shown = [
          for (final e in app.entries)
            if (wanted.isEmpty
                ? e.folder == app.shelf ||
                      app.shelf.isEmpty &&
                          app.startedFromAll &&
                          Shelf.of(app, e) == Shelf.started
                : isInGroup(e.folder, app.shelf) &&
                      foldText('${e.title} ${e.book.author}').contains(wanted))
              e,
        ];
        final folders = wanted.isEmpty ? app.groupsIn(app.shelf) : const <String>[];
        final counts = <String, int>{};
        final covers = <String, List<Entry>>{};
        if (folders.isNotEmpty) {
          for (final e in app.entries) {
            for (var g = e.folder; g.isNotEmpty; g = parentOfGroup(g)) {
              counts[g] = (counts[g] ?? 0) + 1;
              final pile = covers[g] ??= [];
              if (pile.length < _Pile.depth) pile.add(e);
            }
          }
        }
        if (app.sortByTitle) {
          shown.sort((a, b) => foldText(a.title).compareTo(foldText(b.title)));
        }
        final parts = {for (final shelf in Shelf.values) shelf: <Object?>[]};
        // Groups lie at the head of the books not started yet.
        parts[Shelf.unread]!.addAll(folders);
        for (final e in shown) {
          parts[Shelf.of(app, e)]!.add(e);
        }
        final sections = [
          for (final MapEntry(:key, :value) in parts.entries)
            if (value.isNotEmpty) (shelf: key, items: value),
        ];
        // The first place is for adding, but not among the results of a search.
        if (wanted.isEmpty) {
          if (sections.isEmpty) sections.add((shelf: Shelf.unread, items: []));
          sections.first.items.insert(0, null);
        }
        // The books as they lie on screen.
        final order = [
          for (final s in sections) ...s.items.whereType<Entry>(),
        ];
        final gallery = DragScroll(
          builder: (context, scroll, keys) => ShelfDrop(
            app,
            parts: keys,
            present: {for (final s in sections) s.shelf},
            child: CustomScrollView(
            controller: scroll,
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
                      if (HiddenBooks.isNeeded(app))
                        TextButton('Hidden & Missing', onTap: () => unawaited(app.showHidden())),
                      const Spacer(),
                      IconButton(
                        Glyph.minus,
                        label: 'Smaller covers',
                        onTap: () => app.zoomGallery(-1),
                      ),
                      IconButton(
                        Glyph.plus,
                        label: 'Bigger covers',
                        onTap: () => app.zoomGallery(1),
                      ),
                      const SizedBox(width: 6),
                      TextButton(
                        app.isPicking ? 'Done' : 'Select',
                        onTap: app.isPicking ? app.stopPicking : app.startPicking,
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
              if (sections.isEmpty)
                SliverToBoxAdapter(
                  child: Center(
                    child: Text('No books found', style: TextStyle(color: p.quiet)),
                  ),
                ),
              for (final (n, section) in sections.indexed)
                SliverMainAxisGroup(
                  key: keys[section.shelf],
                  slivers: [
                    if (n > 0)
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(side, 40, side, 40),
                        sliver: SliverToBoxAdapter(
                          child: Container(height: 1, color: p.divider),
                        ),
                      ),
                    BookGrid(
                      scale: app.galleryScale,
                      count: count,
                      side: side,
                      length: section.items.length,
                      tile: (i) => switch (section.items[i]) {
                        final Entry entry => Carried(
                          app,
                          entry,
                          key: ValueKey(entry.id),
                          picture: _CarriedCovers(app, entry),
                          child: BookTile(app, entry, order: order),
                        ),
                        final String group => GroupTile(
                          app,
                          group,
                          counts[group] ?? 0,
                          covers[group] ?? const [],
                          key: ValueKey('group $group'),
                        ),
                        _ => _AddTile(app),
                      },
                    ),
                  ],
                ),
              // Room for the bar that lies over the foot while books are picked.
              SliverPadding(padding: EdgeInsets.only(bottom: app.isPicking ? 96 : 48)),
            ],
          ),
          ),
        );
        return Stack(
          fit: StackFit.expand,
          children: [
            gallery,
            if (app.isPicking)
              Positioned(
                left: 12,
                right: 12,
                bottom: 16,
                child: Center(child: PickBar(app, order)),
              ),
          ],
        );
      },
    );
  }
}

/// Whole columns of fixed width, centered as a block.
({int count, double width, double side}) galleryColumns(double room, double scale) {
  final cover = Sizes.coverWidth * scale;
  // Small covers may stand in longer rows.
  final most = (12 / math.min(1, scale)).floor();
  final count = ((room - 96 + Gallery._gap) / (cover + Gallery._gap)).floor().clamp(1, most);
  final width = count * (cover + Gallery._gap) - Gallery._gap;
  return (count: count, width: width, side: (room - width) / 2);
}

class BookGrid extends StatelessWidget {
  const BookGrid({
    super.key,
    required this.count,
    required this.side,
    required this.length,
    required this.tile,
    required this.scale,
  });
  final double scale;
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
        mainAxisExtent: Sizes.coverWidth / Sizes.coverRatio * scale + Gallery._below(context),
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
    Widget step(String label, String group, bool isHere) => DropIntoGroup(
      app,
      group,
      builder: (isOver) => Semantics(
        button: !isHere,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => app.openShelf(group),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            decoration: BoxDecoration(
              color: isOver ? p.hover : null,
              borderRadius: BorderRadius.circular(Sizes.radius),
              border: Border.all(color: isOver ? p.accent : const Color(0x00000000)),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: isHere ? p.ink : p.faint,
              ),
            ),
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
            spacing: 2,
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

/// An empty frame in two halves: for a new group, and for the next book.
class _AddTile extends StatelessWidget {
  const _AddTile(this.app);
  final AppModel app;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    Widget half(Glyph glyph, String label, VoidCallback onTap) => Expanded(
      child: Semantics(
        button: true,
        label: label,
        child: Hover(
          builder: (context, over) => GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Container(
              width: Sizes.coverWidth * app.galleryScale,
              // Over a wallpaper the frame needs a ground to be seen.
              color: over
                  ? p.hover
                  : app.wallpaper.isOn
                  ? p.page.withValues(alpha: .6)
                  : null,
              child: Center(
                child: GlyphIcon(glyph, color: over ? p.quiet : p.faint.withValues(alpha: .6), size: 28),
              ),
            ),
          ),
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.bottomLeft,
            child: SizedBox(
              width: Sizes.coverWidth * app.galleryScale,
              height: Sizes.coverWidth / Sizes.coverRatio * app.galleryScale,
              child: CustomPaint(
                foregroundPainter: _Dashed(p.divider),
                child: Column(
                  children: [
                    half(Glyph.folder, 'New group', () => askNewGroup(app)),
                    half(Glyph.plus, 'Add a book', () => app.chooseFiles(into: app.shelf)),
                  ],
                ),
              ),
            ),
          ),
        ),
        SizedBox(
          height: Gallery._below(context),
          child: Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text('Add a group or a book', style: TextStyle(fontSize: 12.5, color: p.faint)),
          ),
        ),
      ],
    );
  }
}

/// A broken line around, and across the middle.
class _Dashed extends CustomPainter {
  const _Dashed(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final frame = Path()
      ..addRRect(RRect.fromRectAndRadius((Offset.zero & size).deflate(.75), const Radius.circular(4)));
    final middle = Path()
      ..moveTo(12, size.height / 2)
      ..lineTo(size.width - 12, size.height / 2);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    for (final path in [frame, middle]) {
      for (final line in path.computeMetrics()) {
        for (var x = 0.0; x < line.length; x += 11) {
          canvas.drawPath(line.extractPath(x, x + 6), paint);
        }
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
  const BookTile(this.app, this.entry, {super.key, this.actions, this.order = const []});
  final AppModel app;
  final Entry entry;
  final List<(String, VoidCallback)>? actions;

  /// The books around it, for picking a range of them.
  final List<Entry> order;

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
    cover = _Scaled(app.galleryScale, child: cover);
    if (actions case final actions?) {
      cover = _WithActions(actions, child: cover);
    } else {
      cover = PickMark(app, entry, child: cover);
    }
    return Semantics(
      button: actions == null,
      label: entry.title,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: actions == null ? () => clickBook(app, entry, order) : null,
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
              height: Gallery._below(context),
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
                      height: Gallery._line(context),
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

/// Draws a cover, made for its usual size, larger or smaller.
class _Scaled extends StatelessWidget {
  const _Scaled(this.scale, {required this.child});
  final double scale;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    const width = Sizes.coverWidth, height = Sizes.coverWidth / Sizes.coverRatio;
    return SizedBox(
      width: width * scale,
      height: height * scale,
      child: FittedBox(
        child: SizedBox(
          width: width,
          height: height,
          child: Align(alignment: Alignment.bottomLeft, child: child),
        ),
      ),
    );
  }
}

/// What follows the pointer: the cover, and how many books go with it.
class _CarriedCovers extends StatelessWidget {
  const _CarriedCovers(this.app, this.entry);
  final AppModel app;
  final Entry entry;

  @override
  Widget build(BuildContext context) {
    final count = app.isPicked(entry) ? app.picked.length : 1;
    final cover = BookCover(app, entry);
    if (count == 1) return cover;
    final p = Palette.of(context);
    return Stack(
      children: [
        cover,
        Positioned(
          top: 8,
          right: 8,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(color: p.accent, borderRadius: BorderRadius.circular(14)),
            child: Text('$count', style: TextStyle(fontSize: 22, color: CoverColors.ink)),
          ),
        ),
      ],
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
