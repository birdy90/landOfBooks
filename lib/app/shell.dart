import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/native.dart';
import '../gallery/gallery.dart';
import '../reader/flow_reader.dart';
import '../reader/gestures.dart';
import '../reader/note_layer.dart';
import '../reader/note_popover.dart';
import '../reader/page_bar.dart';
import '../reader/reader.dart';
import '../ui/controls.dart';
import '../ui/platform.dart';
import 'desktop_layer.dart';
import '../ui/tokens.dart';
import 'app_model.dart';
import 'book_menu.dart';
import 'book_sheet.dart';
import '../gallery/hidden_books.dart';
import 'name_dialog.dart';
import 'page_tools.dart';
import 'selection_offer.dart';
import 'password_sheet.dart';
import 'settings_panel.dart';
import 'split_view.dart';
import 'title_bar.dart';
import 'wallpaper.dart';

class LandOfBooksApp extends StatelessWidget {
  const LandOfBooksApp(this.app, {super.key, this.error});
  final AppModel? app;

  /// Shown when the library cannot be opened.
  final String? error;

  @override
  Widget build(BuildContext context) => WidgetsApp(
    title: 'LandOfBooks',
    color: Palette.light.ink,
    debugShowCheckedModeBanner: false,
    builder: (context, _) {
      final app = this.app;
      if (app == null) return _Themed(child: Center(child: Text(error ?? '')));
      return ListenableBuilder(
        listenable: app,
        child: _Themed(child: DesktopLayer(child: _Shell(app))),
        builder: (context, child) {
          final media = MediaQuery.of(context);
          return MediaQuery(
            data: switch (app.theme) {
              'light' => media.copyWith(platformBrightness: Brightness.light),
              'dark' => media.copyWith(platformBrightness: Brightness.dark),
              _ => media,
            },
            child: child!,
          );
        },
      );
    },
  );
}

class _Themed extends StatelessWidget {
  const _Themed({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    Native.setBackground(p.page);
    return DefaultTextStyle(
      style: TextStyle(fontFamily: uiFont, fontSize: 13, color: p.ink),
      child: ColoredBox(color: p.page, child: child),
    );
  }
}

class _Shell extends StatelessWidget {
  const _Shell(this.app);
  final AppModel app;

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    // A text field gets its keys first.
    if (!node.hasPrimaryFocus) return KeyEventResult.ignored;
    if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.escape) {
      if (app.question != null) {
        app.answer(false);
        return KeyEventResult.handled;
      }
      if (app.isManaging) {
        app.hideHidden();
        return KeyEventResult.handled;
      }
    }
    // Pages stay as they are behind a panel or a dialog.
    if (app.isCovered) return KeyEventResult.handled;
    final reader = app.active?.reader;
    final keys = HardwareKeyboard.instance;
    if (e is KeyUpEvent || reader == null) return KeyEventResult.ignored;
    if (keys.isMetaPressed || keys.isControlPressed || keys.isAltPressed) {
      return KeyEventResult.ignored;
    }
    final delta = switch (e.logicalKey) {
      LogicalKeyboardKey.space => keys.isShiftPressed ? -1 : 1,
      LogicalKeyboardKey.arrowRight || LogicalKeyboardKey.pageDown => 1,
      LogicalKeyboardKey.arrowLeft || LogicalKeyboardKey.pageUp => -1,
      _ => 0,
    };
    if (delta != 0) {
      reader.turn(delta);
      return KeyEventResult.handled;
    }
    final lines = switch (e.logicalKey) {
      LogicalKeyboardKey.arrowDown => 1,
      LogicalKeyboardKey.arrowUp => -1,
      _ => 0,
    };
    if (lines == 0) return KeyEventResult.ignored;
    // Pages move under the view while they are larger than it, and then turn.
    if (reader.isScroll) {
      reader.slide(lines * 72);
    } else if (!reader.panBy(Offset(0, -lines * 72))) {
      reader.turnVertically(lines);
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Focus(
    autofocus: true,
    focusNode: app.keys,
    onKeyEvent: _onKey,
    child: ListenableBuilder(
      listenable: app,
      builder: (context, _) {
        final p = Palette.of(context);
        final tab = app.active;
        return Stack(
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TitleBar(app),
                Expanded(
                  // The gallery stays, so that it keeps its scroll position.
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Offstage(
                        offstage: tab != null,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            WallpaperView(app.wallpaper),
                            _Legible(
                              app.wallpaper.isPicture,
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  // The gallery keeps its place under the other page.
                                  Offstage(offstage: app.isManaging, child: Overlay.wrap(child: Gallery(app))),
                                  if (app.isManaging) HiddenBooks(app),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (tab != null) SplitView(app, (t) => _BookView(app, t)),
                    ],
                  ),
                ),
              ],
            ),
            if (app.isDropping)
              Positioned.fill(
                child: IgnorePointer(
                  child: Container(
                    margin: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      border: Border.all(color: p.accent, width: 2),
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ),
            if (app.hasSettings) SettingsPanel(app),
            if (app.notice case final text?) _Notice(text),
            if (app.lost case final entry?) _LostDialog(app, entry),
            if (app.question case final question?) _QuestionDialog(app, question),
            if (app.prompting case final prompt?) NameDialog(app, prompt, key: ObjectKey(prompt)),
            if (app.editing case final entry?)
              BookSheet(app, entry, key: ObjectKey(entry)),
          ],
        );
      },
    ),
  );
}

/// Gives text a rim of the page's color, so that it can be read on a picture.
class _Legible extends StatelessWidget {
  const _Legible(this.isNeeded, {required this.child});
  final bool isNeeded;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final rim = Shadow(color: Palette.of(context).page, blurRadius: 4);
    return DefaultTextStyle.merge(
      style: TextStyle(shadows: isNeeded ? [rim, rim, rim] : const []),
      child: child,
    );
  }
}

/// The page, the places to click for turning it, and a quiet line below.
class _BookView extends StatelessWidget {
  const _BookView(this.app, this.tab);
  final AppModel app;
  final BookTab tab;

  Future<void> _wordMenu(Reader reader, Offset at) async {
    // With a selection the click is about it, otherwise about the word under it.
    if (reader.hasSelection) {
      if (await Native.popUpMenu(['Copy'], at) == 0) app.run('copy');
      return;
    }
    final word = reader.markWord(at);
    if (word == null) return;
    // Only macOS has a dictionary to ask.
    final chosen = await Native.popUpMenu([
      if (isMac) 'Look Up “${word.text}”',
      'Copy',
    ], at);
    switch (chosen == null || isMac ? chosen : chosen + 1) {
      case 0:
        await Native.showDefinition(word.text, word.baseline, word.fontSize);
      case 1:
        app.run('copy');
      default:
        reader.clearMark();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Palette.of(context), p = theme;
    if (tab.error case final error?) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(40),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '“${tab.entry.title}” did not open',
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                error,
                textAlign: TextAlign.center,
                style: TextStyle(color: p.quiet, height: 1.35),
              ),
              const SizedBox(height: 18),
              if (tab.entry.reflow) ...[
                TextButton(
                  'Show Original Pages',
                  isMain: true,
                  onTap: () => app.turnOffReflow(tab),
                ),
                const SizedBox(height: 8),
              ],
              TextButton(
                'Close Tab',
                isMain: !tab.entry.reflow,
                onTap: () => app.close(tab),
              ),
            ],
          ),
        ),
      );
    }
    if (tab.isLocked) return PasswordSheet(app, tab);
    final reader = tab.reader;
    if (reader == null) return const SizedBox.expand();
    void turn(int delta) {
      if (!app.hasForceClicked) reader.turn(delta);
    }

    final paper = app.paperOf(reader);
    // White pages lie on the theme's desk, all others on a desk of their own color.
    final desk = !reader.isFlow && paper == Paper.white
        ? theme
        : paper.palette(theme);
    final isDecorated = app.wallpaper.isOn && app.wallpaper.isEverywhere;
    final page = Column(
      children: [
        Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              PageGestures(
                reader,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // A single click only takes the mark away. Double and force clicks come
                    // from AppKit, which knows the user's speed and pressure settings.
                    Listener(
                      behavior: HitTestBehavior.opaque,
                      onPointerDown: (e) {
                        reader.offersBookmark.value = false;
                        app.hasForceClicked = false;
                        final isPrimary = e.buttons == kPrimaryButton;
                        if (isPrimary) reader.clearMark();
                        app.pressedAt = isPrimary ? e.localPosition : null;
                        if (isPrimary) app.countClick(e.localPosition, e.timeStamp);
                      },
                      // A tap gesture is lost when the mouse moves by two points, and a
                      // click on a link often does.
                      onPointerUp: (e) {
                        final from = app.pressedAt;
                        if (from == null || app.hasForceClicked) return;
                        if (reader.isNoting) {
                          if (reader.takeNote(e.localPosition, from: from)
                              case final note?) {
                            app.addNote(note);
                          }
                          return;
                        }
                        if (app.openNote != null) app.closeMark();
                        if ((e.localPosition - from).distance >= 5) return;
                        if (app.clicks == 3 && e.kind == PointerDeviceKind.mouse) {
                          reader.selectParagraph(from);
                          reader.offersBookmark.value = reader.hasSelection;
                        } else {
                          reader.tap(from);
                        }
                      },
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        supportedDevices: const {PointerDeviceKind.mouse},
                        dragStartBehavior: DragStartBehavior.down,
                        onPanStart: (d) => reader.dragStart(
                          d.localPosition,
                          canMove: app.dragsPages,
                        ),
                        onPanUpdate: (d) =>
                            reader.dragTo(d.localPosition, d.delta),
                        onPanEnd: (_) => reader.offersBookmark.value =
                            !reader.isNoting && reader.hasSelection,
                        onSecondaryTapUp: (d) =>
                            _wordMenu(reader, d.globalPosition),
                        child: reader.view(
                          desk,
                          tint: paper.tint(theme),
                          onWallpaper: isDecorated,
                        ),
                      ),
                    ),
                    if (!reader.isScroll) ...[
                      Align(
                        alignment: Alignment.centerLeft,
                        child: _TurnZone(app, Glyph.back, () => turn(-1)),
                      ),
                      Align(
                        alignment: Alignment.centerRight,
                        child: _TurnZone(app, Glyph.forward, () => turn(1)),
                      ),
                    ],
                  ],
                ),
              ),
              NoteLayer(app, reader),
              // The way back stays when the status line, which holds it, is hidden.
              if (!app.showsStatus)
                ListenableBuilder(
                  listenable: reader,
                  builder: (context, _) => switch (reader.backLabel) {
                    final label? => Positioned(
                      left: 12,
                      bottom: 8,
                      child: _BackButton(label, reader.goBack),
                    ),
                    null => const SizedBox.shrink(),
                  },
                ),
              SelectionOffer(app, reader),
              if (reader is FlowReader) NotePopover(reader),
            ],
          ),
        ),
        if (app.showsStatus)
          _Legible(
            isDecorated && app.wallpaper.isPicture,
            child: _StatusLine(app, tab, reader),
          ),
      ],
    );
    return PaletteScope(
      desk,
      child: ColoredBox(
        color: desk.page,
        child: DefaultTextStyle.merge(
          style: TextStyle(color: desk.ink),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (isDecorated) WallpaperView(app.wallpaper),
              PageTools(app, reader, child: PageBar(app, reader, child: page)),
            ],
          ),
        ),
      ),
    );
  }
}

class _TurnZone extends StatelessWidget {
  const _TurnZone(this.app, this.glyph, this.onTap);
  final AppModel app;
  final Glyph glyph;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Hover(
    builder: (context, over) => Listener(
      onPointerDown: (_) => app.hasForceClicked = false,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 52,
          height: double.infinity,
          child: Center(
            child: AnimatedOpacity(
              opacity: over ? 1 : 0,
              duration: Motion.quick,
              child: GlyphIcon(
                glyph,
                color: Palette.of(context).faint,
                size: 18,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _StatusLine extends StatelessWidget {
  const _StatusLine(this.app, this.tab, this.reader);
  final AppModel app;
  final BookTab tab;
  final Reader reader;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: Sizes.statusHeight,
    child: ListenableBuilder(
      listenable: reader,
      builder: (context, _) => Stack(
        fit: StackFit.expand,
        alignment: Alignment.center,
        children: [
          Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (tab.entry.book.format.isNotEmpty) ...[
                  FormatPill(tab.entry.book.format, color: Palette.of(context).faint),
                  const SizedBox(width: 8),
                ],
                Text(
                  reader.status,
                  style: TextStyle(fontSize: 11, color: Palette.of(context).faint),
                ),
              ],
            ),
          ),
          if (reader.backLabel case final label?)
            Positioned(
              left: 12,
              top: 0,
              bottom: 0,
              child: Center(child: _BackButton(label, reader.goBack)),
            ),
          if (tab.entry.id > 0)
            Positioned(
              right: 12,
              top: 0,
              bottom: 0,
              child: Center(
                child: MenuButton(
                  onOpen: (at) => showBookMenu(app, tab.entry, at, tab: tab),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

class _BackButton extends StatelessWidget {
  const _BackButton(this.label, this.onTap);
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Hover(
      builder: (context, over) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: 24,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: over ? p.hover : null,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            children: [
              GlyphIcon(Glyph.back, color: p.accent, size: 11),
              const SizedBox(width: 4),
              Text(label, style: TextStyle(fontSize: 11.5, color: p.accent)),
            ],
          ),
        ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Positioned(
      left: 40,
      right: 40,
      bottom: 48,
      child: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 520),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: p.ink,
            borderRadius: BorderRadius.circular(Sizes.floatingRadius),
            boxShadow: [
              BoxShadow(
                color: p.shadow,
                blurRadius: 16,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Text(text, style: TextStyle(color: p.page)),
        ),
      ),
    );
  }
}

/// Asks what to do about a book whose file is gone.
class _QuestionDialog extends StatelessWidget {
  const _QuestionDialog(this.app, this.question);
  final AppModel app;
  final Question question;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Positioned.fill(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => app.answer(false),
        child: ColoredBox(
          color: p.veil,
          child: Center(
            child: GestureDetector(
              onTap: () {},
              child: Appear(
                child: Floating(
                  width: 420,
                  padding: Sizes.sheet,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        question.title,
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 8),
                      Text(question.text, style: TextStyle(color: p.quiet, height: 1.35)),
                      const SizedBox(height: 18),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          TextButton('Cancel', onTap: () => app.answer(false)),
                          const SizedBox(width: 6),
                          TextButton(question.action, isMain: true, onTap: () => app.answer(true)),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LostDialog extends StatelessWidget {
  const _LostDialog(this.app, this.entry);
  final AppModel app;
  final Entry entry;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Positioned.fill(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: app.forgetLost,
        child: ColoredBox(
          color: p.veil,
          child: Center(
            child: GestureDetector(
              onTap: () {},
              child: Appear(
                child: Floating(
                  width: 420,
                  padding: Sizes.sheet,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '“${entry.title}” was not found',
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'It was last seen at ${entry.path}',
                        style: TextStyle(color: p.quiet, height: 1.35),
                      ),
                      const SizedBox(height: 18),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          TextButton('Remove', onTap: () => app.remove(entry)),
                          const SizedBox(width: 6),
                          TextButton('Cancel', onTap: app.forgetLost),
                          const SizedBox(width: 6),
                          TextButton(
                            'Locate…',
                            isMain: true,
                            onTap: () => app.locate(entry),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
