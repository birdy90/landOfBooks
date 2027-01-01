import 'dart:async';

import 'package:flutter/widgets.dart';

import '../core/native.dart';
import '../reader/paged_reader.dart';
import '../reader/reader.dart';
import '../reader/typefaces.dart';
import '../ui/controls.dart';
import '../ui/short_path.dart';
import '../ui/tokens.dart';
import 'app_model.dart';
import 'group_actions.dart';
import 'system_fonts.dart';
import 'wallpaper_settings.dart';

/// The groups of settings, listed at the left of the panel.
enum _Group {
  general('General', Glyph.settings),
  library('Library', Glyph.folder),
  display('Display', Glyph.pages),
  wallpaper('Wallpaper', Glyph.picture);

  const _Group(this.label, this.glyph);
  final String label;
  final Glyph glyph;
}

/// A panel under its button in the title bar. All settings are in it, a group for each
/// subject, and everything works at once.
class SettingsPanel extends StatefulWidget {
  const SettingsPanel(this.app, {super.key});
  final AppModel app;

  @override
  State<SettingsPanel> createState() => _SettingsPanelState();
}

class _SettingsPanelState extends State<SettingsPanel> {
  /// Over a book, how it is shown comes first.
  late _Group _group = widget.app.active == null ? _Group.general : _Group.display;

  @override
  void initState() {
    super.initState();
    // The names are written in their own faces.
    for (final t in Typeface.values) {
      t.load().then((_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;

    return Positioned.fill(
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => app.run('settings'),
            ),
          ),
          Positioned(
            left: 12,
            right: 12,
            top: app.titleBar.height + 6,
            bottom: 12,
            child: Align(
              alignment: Alignment.topLeft,
              child: GestureDetector(
                onTap: () {},
                child: Appear(
                  // One size for all groups, so that the list does not jump.
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 640, maxHeight: 540),
                    child: Floating(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(width: 156, child: _list(context)),
                          Container(width: .5, color: Palette.of(context).line),
                          Expanded(
                            child: SingleChildScrollView(
                              key: ValueKey(_group),
                              padding: const EdgeInsets.fromLTRB(20, 11, 20, 14),
                              child: switch (_group) {
                                _Group.general => _General(app),
                                _Group.library => _Library(app),
                                _Group.display => _Display(app),
                                _Group.wallpaper => WallpaperSettings(app, _Row.new),
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _list(BuildContext context) {
    final p = Palette.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final g in _Group.values)
            Semantics(
              button: true,
              selected: g == _group,
              child: Hover(
                builder: (context, over) => GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() => _group = g),
                  child: Container(
                    height: 32,
                    margin: const EdgeInsets.only(bottom: 2),
                    padding: const EdgeInsets.symmetric(horizontal: 9),
                    decoration: BoxDecoration(
                      color: g == _group
                          ? p.barTrack
                          : over
                          ? p.hover
                          : null,
                      borderRadius: BorderRadius.circular(Sizes.radius),
                    ),
                    child: Row(
                      children: [
                        GlyphIcon(g.glyph, color: g == _group ? p.ink : p.quiet),
                        const SizedBox(width: 10),
                        Text(g.label, style: TextStyle(color: g == _group ? p.ink : p.quiet)),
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

/// A title on the left and its control on the right.
class _Row extends StatelessWidget {
  const _Row(this.title, this.control);
  final String title;
  final Widget control;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: SizedBox(
      height: 28,
      child: Row(
        children: [
          // The controls begin in one column, unless a label needs more.
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 104),
            child: Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Text(title, style: TextStyle(color: Palette.of(context).quiet)),
            ),
          ),
          Expanded(
            child: Align(alignment: Alignment.centerRight, child: control),
          ),
        ],
      ),
    ),
  );
}

/// A button on a line of its own.
class _Action extends StatelessWidget {
  const _Action(this.label, this.onTap);
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Align(alignment: Alignment.centerLeft, child: TextButton(label, onTap: onTap)),
  );
}

/// Between two groups of settings.
class _Line extends StatelessWidget {
  const _Line();

  @override
  Widget build(BuildContext context) => Container(
    height: .5,
    margin: const EdgeInsets.symmetric(vertical: 7),
    color: Palette.of(context).line,
  );
}

class _Caption extends StatelessWidget {
  const _Caption(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Align(
      alignment: Alignment.centerLeft,
      child: Text(text, style: TextStyle(fontSize: 11, color: Palette.of(context).faint)),
    ),
  );
}

/// What concerns the gallery and the whole app.
class _General extends StatelessWidget {
  const _General(this.app);
  final AppModel app;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      _Row(
        'Sort Books By',
        Segments(
          values: const [false, true],
          value: app.sortByTitle,
          label: (byTitle) => byTitle ? 'Title' : 'Last Opened',
          onPick: app.setSortByTitle,
        ),
      ),
      _Row(
        'Cover Size',
        _Stepper('${(app.galleryScale * 100).round()}%', 'cover size', app.zoomGallery),
      ),
      _Row(
        'Books in Progress First',
        Switch(
          isOn: app.startedFirst,
          label: 'Books in Progress First',
          onTap: () => app.setGrouping(started: !app.startedFirst),
        ),
      ),
      // Only the started books have a part of their own to be gathered in.
      if (app.startedFirst)
        _Row(
          'Include Books from Groups',
          Switch(
            isOn: app.startedFromAll,
            label: 'Include Books from Groups',
            onTap: () => app.setStartedFromAll(!app.startedFromAll),
          ),
        ),
      if (app.startedFirst)
        const _Caption('The home screen also lists the books in progress from all groups.'),
      _Row(
        'Finished Books Last',
        Switch(
          isOn: app.finishedLast,
          label: 'Finished Books Last',
          onTap: () => app.setGrouping(finished: !app.finishedLast),
        ),
      ),
      _Row(
        'File Type on Covers',
        Switch(
          isOn: app.showsFormat,
          label: 'File Type on Covers',
          onTap: () => app.setShowsFormat(!app.showsFormat),
        ),
      ),
      const _Line(),
      _Row(
        'Appearance',
        Segments(
          values: const ['system', 'light', 'dark'],
          value: app.theme,
          label: (t) => '${t[0].toUpperCase()}${t.substring(1)}',
          onPick: app.setTheme,
        ),
      ),
      _Row(
        'After Closing a Tab',
        SizedBox(
          width: 220,
          child: Segments(
            values: const [false, true],
            value: app.closesToGallery,
            label: (gallery) => gallery ? 'Gallery' : 'Next Tab',
            onPick: app.setClosesToGallery,
          ),
        ),
      ),
      _Row(
        'Drag Pages with Mouse',
        Switch(
          isOn: app.dragsPages,
          label: 'Drag Pages with Mouse',
          onTap: () => app.setDragsPages(!app.dragsPages),
        ),
      ),
      const _Caption(
        'Zoomed pages and continuous scroll only. A drag that begins on text selects it.',
      ),
    ],
  );
}

/// The books folder and what is done with the files in it.
class _Library extends StatelessWidget {
  const _Library(this.app);
  final AppModel app;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      _Row(
        'Books Folder',
        app.hasBooksFolder
            ? const SizedBox.shrink()
            : TextButton('Choose…', onTap: () => unawaited(app.chooseBooksFolder())),
      ),
      if (app.hasBooksFolder)
        SizedBox(
          height: 28,
          child: Row(
            children: [
              Expanded(
                child: Text(
                  switch (app.booksFolder) {
                    final folder? => shortPath(folder),
                    null => 'The folder was not found',
                  },
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12.5),
                ),
              ),
              IconButton(
                Glyph.close,
                label: 'Stop adding books from this folder',
                size: const Size(24, 24),
                iconSize: 9,
                onTap: app.removeBooksFolder,
              ),
              if (app.booksFolder case final folder?)
                TextButton('Open', onTap: () => unawaited(Native.openFolder(folder))),
            ],
          ),
        ),
      _Caption('Books you put into this folder are added by themselves.'),
      if (app.booksFolder != null) ...[
        _Action('Move All Books into This Folder', () => askGather(app)),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(
            children: [
              const Expanded(child: Text('Keep Groups as Subfolders')),
              Switch(
                isOn: app.isMirroring,
                label: 'Keep Groups as Subfolders',
                onTap: () => askMirroring(app),
              ),
            ],
          ),
        ),
        _Caption(
          app.isMirroring
              ? 'Grouping a book in this folder moves its file into a subfolder.'
              : 'Groups exist only in the app, and files stay where they are.',
        ),
        _Action('Move All Books Out of Subfolders', () => askFlatten(app)),
      ],
      if (app.groups.isNotEmpty) _Action('Remove All Groups', () => askResetGroups(app)),
      if (app.isMovingFiles) _Caption('Moving files…'),
    ],
  );
}

/// How books are shown: the one on screen, then all books of each kind, its own first.
class _Display extends StatelessWidget {
  const _Display(this.app);
  final AppModel app;

  @override
  Widget build(BuildContext context) {
    final reader = app.active?.reader;
    final text = [
      const _Caption('All text books: EPUB, FB2, MOBI and others'),
      _TextSettings(app),
      _Row('Page Color', _Papers(app.textPaper, (to) => app.setPaper(isFlow: true, to: to))),
    ];
    final pages = [
      const _Caption('All page books: PDF, DjVu and comics'),
      _Row(
        'Space Between Pages',
        ListenableBuilder(
          listenable: Listenable.merge([reader]),
          builder: (context, _) => Segments(
            values: const [0, 1, 2],
            // Until one is picked, it differs with the way the pages are shown.
            value: reader is PagedReader ? reader.gapLevel : app.pageGap ?? -1,
            label: (g) => const ['None', 'Small', 'Large'][g],
            onPick: app.setPageGap,
          ),
        ),
      ),
      _Row('Page Color', _Papers(app.pagePaper, (to) => app.setPaper(isFlow: false, to: to))),
    ];
    final isPages = reader != null && !reader.isFlow;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _Row(
          'Show Status Bar',
          Switch(
            isOn: app.showsStatus,
            label: 'Show Status Bar',
            onTap: () => app.setShowsStatus(!app.showsStatus),
          ),
        ),
        const _Caption('The line under the pages with their numbers.'),
        const _Line(),
        if (reader != null) ...[_ThisBook(app, reader), const _Line()],
        ...isPages ? pages : text,
        const _Line(),
        ...isPages ? text : pages,
      ],
    );
  }
}

/// What is kept for this book alone.
class _ThisBook extends StatelessWidget {
  const _ThisBook(this.app, this.reader);
  final AppModel app;
  final Reader reader;

  @override
  Widget build(BuildContext context) {
    // A local, so that a test of its type holds.
    final reader = this.reader;
    return Column(
      children: [
        _Caption('This book only'),
        ListenableBuilder(
          listenable: reader,
          builder: (context, _) => Column(
            children: [
              if (app.active!.entry.book.format case 'pdf' || 'djvu') ...[
                // Stays while it is on, so that it can always be turned off.
                if (app.active!.entry.reflow || (reader is PagedReader && reader.canReflow))
                  _Row(
                    'Read as Text',
                    Switch(
                      isOn: app.active!.entry.reflow,
                      label: 'Read as Text',
                      onTap: () => app.setReadingMode(reflow: !app.active!.entry.reflow),
                    ),
                  ),
                if (app.active!.entry.reflow || (reader is PagedReader && reader.canReflow))
                  const _Caption(
                    'The text alone, fitted to the window like an e-book. Pictures and tables are lost.',
                  ),
                if (!app.active!.entry.reflow)
                  _Row(
                    'Cut Off Blank Margins',
                    Switch(
                      isOn: app.active!.entry.crop,
                      label: 'Cut Off Blank Margins',
                      onTap: () => app.setReadingMode(crop: !app.active!.entry.crop),
                    ),
                  ),
              ],
              if (reader.isFlow)
                _Row('Text Size', _Stepper(reader.zoomLabel, 'text size', reader.zoomStep)),
              _Row(
                'Reading Mode',
                Segments(
                  values: const [false, true],
                  value: reader.look.scroll,
                  label: (s) => s ? 'Continuous Scroll' : 'Page by Page',
                  onPick: (s) => reader.setPages(scroll: s),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The typography of all books of flowing text.
class _TextSettings extends StatelessWidget {
  const _TextSettings(this.app);
  final AppModel app;

  @override
  Widget build(BuildContext context) {
    final options = app.options;
    void set(ReadingOptions to) => app.setOptions(to);
    return Column(
      children: [
        // Too many names to stand next to the title.
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Segments(
            isFitted: true,
            values: Typeface.values,
            value: options.typeface,
            label: (t) => t.label,
            // Its own letters are too wide for the space.
            fontOf: (t) => t == Typeface.openDyslexic ? uiFont : t.family,
            onPick: (t) => set(options.copyWith(typeface: t)),
          ),
        ),
        SystemFonts(
          value: options.typeface,
          row: _Row.new,
          onPick: (t) => set(options.copyWith(typeface: t)),
        ),
        _Row(
          'Line Spacing',
          _Stepper(
            options.lineHeight.toStringAsFixed(1),
            'line spacing',
            (d) => set(
              options.copyWith(
                lineHeight: (options.lineHeight + d * .1).clamp(
                  ReadingOptions.minLine,
                  ReadingOptions.maxLine,
                ),
              ),
            ),
          ),
        ),
        _Row(
          'Text Margins',
          Segments(
            values: const [0, 1, 2],
            value: options.margins,
            label: (m) => const ['Narrow', 'Normal', 'Wide'][m],
            onPick: (m) => set(options.copyWith(margins: m)),
          ),
        ),
        _Row(
          'Justify Text',
          Switch(
            isOn: options.justify,
            label: 'Justify Text',
            onTap: () => set(options.copyWith(justify: !options.justify)),
          ),
        ),
        _Row(
          'Keep the Book’s Own Styles',
          Switch(
            isOn: options.bookStyles,
            label: 'Keep the Book’s Own Styles',
            onTap: () => app.run('bookStyles'),
          ),
        ),
        const _Caption('The indents, alignment and emphasis the publisher chose.'),
        _Row(
          'Hyphenate Words',
          Switch(isOn: options.hyphens, label: 'Hyphenate Words', onTap: () => app.run('hyphens')),
        ),
      ],
    );
  }
}

/// The backgrounds as small round samples.
class _Papers extends StatelessWidget {
  const _Papers(this.value, this.onPick);
  final Paper value;
  final ValueChanged<Paper> onPick;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    Widget sample(Paper paper) {
      final own = paper.palette(p);
      return Semantics(
        button: true,
        selected: paper == value,
        label: paper.label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onPick(paper),
          child: AnimatedContainer(
            duration: Motion.quick,
            width: 28,
            height: 28,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: p.accent.withValues(alpha: paper == value ? 1 : 0),
                width: 1.5,
              ),
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: p.coverEdge, width: .5),
                color: own.page,
                // Automatic is half light, half dark.
                gradient: paper == Paper.auto
                    ? LinearGradient(
                        colors: [
                          Palette.light.page,
                          Palette.light.page,
                          Palette.dark.page,
                          Palette.dark.page,
                        ],
                        stops: const [0, .5, .5, 1],
                      )
                    : null,
              ),
              child: paper == Paper.auto
                  ? null
                  : Center(
                      child: Text('A', style: TextStyle(fontSize: 11, color: own.ink)),
                    ),
            ),
          ),
        ),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 76,
          child: Text(
            value.label,
            textAlign: TextAlign.right,
            style: TextStyle(fontSize: 12, color: p.faint),
          ),
        ),
        const SizedBox(width: 10),
        for (final paper in Paper.values) ...[
          if (paper != Paper.auto) const SizedBox(width: 6),
          sample(paper),
        ],
      ],
    );
  }
}

class _Stepper extends StatelessWidget {
  const _Stepper(this.value, this.name, this.onStep);
  final String value;
  final String name;
  final ValueChanged<int> onStep;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      IconButton(
        Glyph.minus,
        label: 'Less $name',
        size: const Size(30, 26),
        iconSize: 12,
        onTap: () => onStep(-1),
      ),
      SizedBox(width: 44, child: Text(value, textAlign: TextAlign.center)),
      IconButton(
        Glyph.plus,
        label: 'More $name',
        size: const Size(30, 26),
        iconSize: 12,
        onTap: () => onStep(1),
      ),
    ],
  );
}
