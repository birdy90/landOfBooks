import 'dart:async';

import 'package:flutter/widgets.dart';

import '../app/app_model.dart';
import '../ui/controls.dart';
import '../ui/tokens.dart';
import 'gallery.dart';

/// The books that are not in sight: removed from the gallery, or without their file.
class HiddenBooks extends StatelessWidget {
  const HiddenBooks(this.app, {super.key});
  final AppModel app;

  static bool isNeeded(AppModel app) => app.hidden.isNotEmpty || app.entries.any((e) => e.isMissing);

  static String _count(int n) => n == 1 ? '1 book' : '$n books';

  void _trash(List<Entry> books, {Entry? one}) => app.ask((
    title: one == null
        ? 'Move ${_count(books.length)} to the Trash?'
        : 'Move “${one.title}” to the Trash?',
    text:
        '${one == null ? 'The files go' : 'The file goes'} to the Trash. '
        'Progress, bookmarks and notes are deleted and do not come back.',
    action: 'Move to Trash',
    run: () => unawaited(app.trash(books)),
  ));

  void _forget(List<Entry> books, {Entry? one}) => app.ask((
    title: one == null ? 'Clear ${_count(books.length)}?' : 'Delete “${one.title}”?',
    text: 'Progress, bookmarks and notes are deleted and do not come back.',
    action: one == null ? 'Clear' : 'Delete',
    run: () => unawaited(app.forget(books)),
  ));

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final found = app.hiddenFound, missing = app.missing;
    return LayoutBuilder(
      builder: (context, box) {
        final (:count, :width, :side) = galleryColumns(box.maxWidth, app.galleryScale);

        Widget heading(String title, List<Widget> buttons) => SliverPadding(
          padding: EdgeInsets.fromLTRB(side, 12, side, 20),
          sliver: SliverToBoxAdapter(
            child: Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Text(
                    title,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                ),
                ...buttons,
              ],
            ),
          ),
        );

        Widget grid(List<Entry> books, List<(String, VoidCallback)> Function(Entry) actions) =>
            BookGrid(
              scale: app.galleryScale,
              count: count,
              side: side,
              length: books.length,
              tile: (i) =>
                  BookTile(app, books[i], key: ValueKey(books[i].id), actions: actions(books[i])),
            );

        return CustomScrollView(
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(side, 24, side, 28),
              sliver: SliverToBoxAdapter(
                child: Row(
                  children: [
                    IconButton(Glyph.back, label: 'Back to the gallery', onTap: app.hideHidden),
                    const SizedBox(width: 8),
                    const Text(
                      'Hidden & Missing',
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
            ),
            if (found.isEmpty && missing.isEmpty)
              SliverToBoxAdapter(
                child: Center(
                  child: Text('Every book is in the gallery.', style: TextStyle(color: p.quiet)),
                ),
              ),
            if (found.isNotEmpty) ...[
              heading('Hidden', [
                TextButton(
                  'Restore All',
                  onTap: () => app.ask((
                    title: 'Restore ${_count(found.length)}?',
                    text: 'They come back to the gallery with their progress and notes.',
                    action: 'Restore All',
                    run: () => unawaited(app.restore(found)),
                  )),
                ),
                TextButton('Move All to Trash', onTap: () => _trash(found)),
              ]),
              grid(
                found,
                (e) => [
                  ('Restore', () => unawaited(app.restore([e]))),
                  ('Delete', () => _trash([e], one: e)),
                ],
              ),
            ],
            // The line between the groups of the gallery.
            if (found.isNotEmpty && missing.isNotEmpty)
              SliverPadding(
                padding: EdgeInsets.fromLTRB(side, 40, side, 28),
                sliver: SliverToBoxAdapter(child: Container(height: 1, color: p.divider)),
              ),
            if (missing.isNotEmpty) ...[
              heading('Missing', [TextButton('Clear Missing', onTap: () => _forget(missing))]),
              grid(
                missing,
                (e) => [
                  ('Find…', () => unawaited(app.findMissing(e))),
                  ('Delete', () => _forget([e], one: e)),
                ],
              ),
            ],
            const SliverPadding(padding: EdgeInsets.only(bottom: 48)),
          ],
        );
      },
    );
  }
}
