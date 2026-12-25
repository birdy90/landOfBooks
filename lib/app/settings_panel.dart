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

/// A small panel over the bottom bar. Everything in it works at once.
class SettingsPanel extends StatefulWidget {
  const SettingsPanel(this.app, {super.key});
  final AppModel app;

  @override
  State<SettingsPanel> createState() => _SettingsPanelState();
}

class _SettingsPanelState extends State<SettingsPanel> {
  /// Over a book, the settings of the whole app are shown too.
  bool _showsAll = false;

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
    final app = widget.app, reader = app.active?.reader;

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
            top: 56,
            bottom: 60,
            child: Align(
              alignment: reader == null ? Alignment.center : Alignment.bottomCenter,
              child: GestureDetector(
                onTap: () {},
                child: Appear(
                  child: Floating(
                    width: 430,
                    padding: const EdgeInsets.fromLTRB(18, 11, 18, 11),
                    // A low window does not have room for all of it.
                    child: SingleChildScrollView(
                      child: reader == null
                          ? _GallerySettings(app)
                          : Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _BookSettings(app, reader),
                                // They end with the appearance, which is for both.
                                if (_showsAll) _GallerySettings(app) else _Appearance(app),
                                const SizedBox(height: 4),
                                TextButton(
                                  _showsAll ? 'Hide App Settings' : 'Show App Settings',
                                  onTap: () => setState(() => _showsAll = !_showsAll),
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

/// Light, dark, or as the system is.
class _Appearance extends StatelessWidget {
  const _Appearance(this.app);
  final AppModel app;

  @override
  Widget build(BuildContext context) {
    return _Row(
      'Appearance',
      Segments(
        values: const ['system', 'light', 'dark'],
        value: app.theme,
        label: (t) => '${t[0].toUpperCase()}${t.substring(1)}',
        onPick: app.setTheme,
      ),
    );
  }
}

/// What concerns the gallery and the whole app. Everything about a page is in the book,
/// where the change can be seen.
class _GallerySettings extends StatelessWidget {
  const _GallerySettings(this.app);
  final AppModel app;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      _Row(
        'Sort By',
        Segments(
          values: const [false, true],
          value: app.sortByTitle,
          label: (byTitle) => byTitle ? 'Title' : 'Recent',
          onPick: app.setSortByTitle,
        ),
      ),
      _Row(
        'Started First',
        Switch(
          isOn: app.startedFirst,
          label: 'Started First',
          onTap: () => app.setGrouping(started: !app.startedFirst),
        ),
      ),
      // Only the started books have a part of their own to be gathered in.
      if (app.startedFirst)
        _Row(
          'All Started on Home',
          Switch(
            isOn: app.startedFromAll,
            label: 'All Started on Home',
            onTap: () => app.setStartedFromAll(!app.startedFromAll),
          ),
        ),
      _Row(
        'Finished Last',
        Switch(
          isOn: app.finishedLast,
          label: 'Finished Last',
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
      _Caption('New books in it are added by themselves.'),
      if (app.booksFolder != null) ...[
        _Action('Gather All Books Here', () => askGather(app)),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(
            children: [
              const Expanded(child: Text('Match Groups to Subfolders')),
              Switch(
                isOn: app.isMirroring,
                label: 'Match Groups to Subfolders',
                onTap: () => askMirroring(app),
              ),
            ],
          ),
        ),
        _Caption(
          app.isMirroring
              ? 'Grouping a book in this folder moves its file into a subfolder.'
              : 'Groups are kept in the library only.',
        ),
        _Action('Flatten Folder Structure', () => askFlatten(app)),
      ],
      if (app.groups.isNotEmpty) _Action('Reset Groups', () => askResetGroups(app)),
      if (app.isMovingFiles) _Caption('Moving files…'),
      const _Line(),
      WallpaperSettings(app, _Row.new),
      _Appearance(app),
    ],
  );
}

/// What concerns the book on screen and all books of its kind.
class _BookSettings extends StatelessWidget {
  const _BookSettings(this.app, this.reader);
  final AppModel app;
  final Reader reader;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _ThisBook(app, reader),
        const _Line(),
        _Caption(
          reader.isFlow ? 'All books of flowing text' : 'All PDF, DjVu and fixed-page books',
        ),
        if (reader.isFlow) _TextSettings(app),
        if (reader case final PagedReader pages)
          _Row(
            'Page Gap',
            ListenableBuilder(
              listenable: reader,
              builder: (context, _) => Segments(
                values: const [0, 1, 2],
                value: pages.gapLevel,
                label: (g) => const ['None', 'Smaller', 'Bigger'][g],
                onPick: app.setPageGap,
              ),
            ),
          ),
        _Row('Background', _Papers(app.paperOf(reader), (to) => app.setPaper(reader, to))),
        // Says why there is nothing about the text.
        if (!reader.isFlow) _Caption('Pages are fixed: no font or margin settings.'),
        const _Line(),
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
        _Caption('This book'),
        ListenableBuilder(
          listenable: reader,
          builder: (context, _) => Column(
            children: [
              if (app.active!.entry.book.format case 'pdf' || 'djvu') ...[
                // Stays while it is on, so that it can always be turned off.
                if (app.active!.entry.reflow || (reader is PagedReader && reader.canReflow))
                  _Row(
                    'Reflow Text',
                    Switch(
                      isOn: app.active!.entry.reflow,
                      label: 'Reflow Text',
                      onTap: () => app.setReadingMode(reflow: !app.active!.entry.reflow),
                    ),
                  ),
                if (!app.active!.entry.reflow)
                  _Row(
                    'Crop Margins',
                    Switch(
                      isOn: app.active!.entry.crop,
                      label: 'Crop Margins',
                      onTap: () => app.setReadingMode(crop: !app.active!.entry.crop),
                    ),
                  ),
              ],
              if (reader.isFlow)
                _Row('Text Size', _Stepper(reader.zoomLabel, 'text size', reader.zoomStep)),
              _Row(
                'View',
                Segments(
                  values: const [false, true],
                  value: reader.look.scroll,
                  label: (s) => s ? 'Continuous Scroll' : 'Pages',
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
          'Margins',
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
          'Use Book Styles',
          Switch(
            isOn: options.bookStyles,
            label: 'Use Book Styles',
            onTap: () => app.run('bookStyles'),
          ),
        ),
        _Row(
          'Hyphenation',
          Switch(isOn: options.hyphens, label: 'Hyphenation', onTap: () => app.run('hyphens')),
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
