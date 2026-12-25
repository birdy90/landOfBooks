import 'dart:math' as math;

import 'dart:io';

import 'package:flutter/widgets.dart';

/// Every color of the app. Nothing else may define one.
class Palette {
  const Palette._({
    required this.isDark,
    required this.page,
    required this.chrome,
    required this.tab,
    required this.hover,
    required this.line,
    required this.ink,
    required this.quiet,
    required this.faint,
    required this.accent,
    required this.warning,
    required this.wordMark,
    required this.selection,
    required this.barTrack,
    required this.barFill,
    required this.knob,
    required this.coverFill,
    required this.coverEdge,
    required this.shadow,
    required this.veil,
  });

  final bool isDark;

  /// The reading page and the gallery.
  final Color page;

  /// The title bar.
  final Color chrome;

  /// The active tab.
  final Color tab;
  final Color hover;
  final Color line;

  /// A line that is meant to be seen.
  Color get divider => ink.withValues(alpha: isDark ? .18 : .15);

  /// Text, from strongest to weakest.
  final Color ink;
  final Color quiet;
  final Color faint;
  final Color accent;

  /// Something the user has to do again.
  final Color warning;

  /// Behind a word that was looked up.
  final Color wordMark;

  /// Behind what a search found.
  Color get found => const Color(0x80FF9F0A);

  /// Behind selected text. Used on pages, which are white in both themes.
  final Color selection;

  /// The progress bar under a cover, and the page slider.
  final Color barTrack;
  final Color barFill;

  /// The round part of a switch.
  final Color knob;

  /// A book without a cover picture.
  final Color coverFill;
  final Color coverEdge;
  final Color shadow;

  /// Over the window while a dialog is open.
  final Color veil;

  static const light = Palette._(
    isDark: false,
    page: Color(0xFFFFFFFF),
    chrome: Color(0xFFF3F3F4),
    tab: Color(0xFFFFFFFF),
    hover: Color(0x0D000000),
    line: Color(0x14000000),
    ink: Color(0xFF1C1C1E),
    quiet: Color(0xFF6E6E73),
    faint: Color(0xFF8E8E93),
    accent: Color(0xFF3B82F6),
    warning: Color(0xFFC0392B),
    wordMark: Color(0x55FFD54A),
    selection: Color(0x4D3B82F6),
    barTrack: Color(0x1A000000),
    barFill: Color(0xFF8E8E93),
    knob: Color(0xFFFFFFFF),
    coverFill: Color(0xFFF5F4F1),
    coverEdge: Color(0x1F000000),
    shadow: Color(0x24000000),
    veil: Color(0x33000000),
  );

  static const dark = Palette._(
    isDark: true,
    page: Color(0xFF1C1C1E),
    chrome: Color(0xFF29292B),
    tab: Color(0xFF424245),
    hover: Color(0x14FFFFFF),
    line: Color(0x1FFFFFFF),
    ink: Color(0xFFE4E4E6),
    quiet: Color(0xFFA9A9AE),
    faint: Color(0xFF85858A),
    accent: Color(0xFF5B9BFF),
    warning: Color(0xFFFF8A7A),
    wordMark: Color(0x55C79A1E),
    selection: Color(0x4D3B82F6),
    barTrack: Color(0x24FFFFFF),
    barFill: Color(0xFF98989D),
    knob: Color(0xFFF2F2F4),
    coverFill: Color(0xFF333335),
    coverEdge: Color(0x26FFFFFF),
    shadow: Color(0x66000000),
    veil: Color(0x80000000),
  );

  /// The palette of the paper around [context], or of the theme.
  static Palette of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PaletteScope>()?.palette ?? ofTheme(context);
  static Palette ofTheme(BuildContext context) =>
      MediaQuery.platformBrightnessOf(context) == Brightness.dark ? dark : light;

  /// The same accents on another ground.
  Palette _on(Color page, Color ink) {
    Color mix(double share) => Color.lerp(ink, page, share)!;
    return Palette._(
      isDark: isDark,
      page: page,
      chrome: chrome,
      tab: tab,
      hover: hover,
      line: line,
      ink: ink,
      quiet: mix(.32),
      faint: mix(.48),
      accent: accent,
      warning: warning,
      wordMark: wordMark,
      selection: selection,
      barTrack: barTrack,
      barFill: mix(.45),
      knob: knob,
      coverFill: coverFill,
      coverEdge: coverEdge,
      shadow: shadow,
      veil: veil,
    );
  }

  /// A color set by a book, kept readable on this theme's page.
  Color fromBook(int argb) {
    final color = Color(argb);
    if (!isDark) return color;
    final hsl = HSLColor.fromColor(color);
    return hsl.withLightness(1 - hsl.lightness * .85).toColor();
  }

  /// A background set by a book. At night light ones turn dark and quiet, and dark ones
  /// stay as they are.
  Color ground(int argb) {
    final color = Color(argb);
    final hsl = HSLColor.fromColor(color);
    if (!isDark || hsl.lightness < .3) return color;
    return hsl
        .withLightness(.3 - hsl.lightness * .1)
        .withSaturation(math.min(hsl.saturation * .5, .4))
        .toColor();
  }

  /// [color] moved away from [ground] until it can be read on it.
  Color readable(Color color, Color ground) {
    if (contrast(color, ground) >= 4) return color;
    final goesUp = ground.computeLuminance() < .18;
    var hsl = HSLColor.fromColor(color);
    while (contrast(hsl.toColor(), ground) < 4) {
      final next = (hsl.lightness + (goesUp ? .05 : -.05)).clamp(0.0, 1.0);
      if (next == hsl.lightness) break;
      hsl = hsl.withLightness(next);
    }
    return hsl.toColor();
  }
}

/// Gives a part of the window the colors of its paper.
class PaletteScope extends InheritedWidget {
  const PaletteScope(this.palette, {super.key, required super.child});
  final Palette palette;

  @override
  bool updateShouldNotify(PaletteScope old) => old.palette != palette;
}

/// Grounds of the covers the app draws, and the lettering on them.
abstract final class CoverColors {
  static const all = [
    Color(0xFF2F4858), // slate
    Color(0xFF33658A), // blue
    Color(0xFF2E6F5E), // green
    Color(0xFF6B7A3A), // olive
    Color(0xFFA8632A), // amber
    Color(0xFF9B3D3D), // red
    Color(0xFF6D466B), // plum
    Color(0xFF4A4A4F), // graphite
  ];
  static const ink = Color(0xFFF7F3EA);
  static const faint = Color(0xB3F7F3EA);

  /// Chosen in place of a color: the drawn cover and no picture.
  static const noPicture = 255;

  /// [chosen] counts from 1; 0 and [noPicture] pick one by the book, so that neighbors
  /// differ.
  static Color of(int chosen, int book) =>
      all[(chosen > 0 && chosen <= all.length ? chosen - 1 : book * 3) % all.length];
}

/// The background of a page.
enum Paper {
  auto('Automatic'),
  white('White'),
  paper('Paper'),
  sepia('Sepia'),
  gray('Gray'),
  black('Black');

  const Paper(this.label);
  final String label;

  static Paper named(String? name, Paper otherwise) =>
      values.where((p) => p.name == name).firstOrNull ?? otherwise;

  static final _paper = Palette.light._on(const Color(0xFFF9F6EF), const Color(0xFF26231F));
  static final _sepia = Palette.light._on(const Color(0xFFF2E6CF), const Color(0xFF46382A));
  static final _gray = Palette.dark._on(const Color(0xFF414144), const Color(0xFFDCDCDF));
  static final _black = Palette.dark._on(const Color(0xFF000000), const Color(0xFFB9B9BE));

  Palette palette(Palette theme) => switch (this) {
    auto => theme,
    white => Palette.light,
    paper => _paper,
    sepia => _sepia,
    gray => _gray,
    black => _black,
  };

  /// Turns black on white into the colors of this paper. Light papers are multiplied with
  /// the page. For dark ones the lightness is turned over and the hues stay, so a red
  /// line is still red. Null when nothing has to change.
  ColorFilter? tint(Palette theme) {
    final p = palette(theme), page = p.page, ink = p.ink;
    if (page == const Color(0xFFFFFFFF)) return null;
    if (!p.isDark) {
      return ColorFilter.matrix([
        page.r, 0, 0, 0, 0, //
        0, page.g, 0, 0, 0, //
        0, 0, page.b, 0, 0, //
        0, 0, 0, 1, 0, //
      ]);
    }
    const light = [.2126, .7152, .0722];
    List<double> row(int at, double from, double to) {
      final range = to - from;
      return [
        for (final (i, l) in light.indexed) ((i == at ? 1 : 0) - 2 * l) * range,
        0,
        // The last column counts in 0 to 255.
        (range + from) * 255,
      ];
    }

    return ColorFilter.matrix([
      ...row(0, page.r, ink.r),
      ...row(1, page.g, ink.g),
      ...row(2, page.b, ink.b),
      0, 0, 0, 1, 0, //
    ]);
  }
}

double contrast(Color a, Color b) {
  final (x, y) = (a.computeLuminance() + .05, b.computeLuminance() + .05);
  return x > y ? x / y : y / x;
}

/// How long things take to change. Nothing moves when the user has asked macOS for less
/// motion.
abstract final class Motion {
  static bool isReduced = false;

  /// Hovering, switches and small panels.
  static Duration get quick => isReduced ? Duration.zero : const Duration(milliseconds: 120);

  /// Things that change their place.
  static Duration get move => isReduced ? Duration.zero : const Duration(milliseconds: 180);
  static const curve = Curves.easeOut;
}

abstract final class Sizes {
  static const tabHeight = 28.0;
  static const tabMaxWidth = 250.0;

  /// A short title still gets a tab that is easy to hit.
  static const tabMinFit = 104.0;
  static const tabMinWidth = 40.0;
  static const radius = 7.0;

  /// Panels, the bar, notes and sheets.
  static const floatingRadius = 12.0;
  static const sheet = EdgeInsets.fromLTRB(24, 22, 16, 16);
  static const statusHeight = 36.0;
  static const sidebarWidth = 368.0;
  static const coverWidth = 148.0;
  static const coverRatio = 2 / 3;
}

final uiFont = Platform.isMacOS
    ? '.AppleSystemUIFont'
    : Platform.isWindows
    ? 'Segoe UI'
    : 'sans-serif';
