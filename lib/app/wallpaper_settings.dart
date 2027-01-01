import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../reader/page_bar.dart';
import '../ui/controls.dart';
import '../ui/tokens.dart';
import 'app_model.dart';
import 'wallpaper.dart';

/// The wallpaper part of the gallery's settings.
class WallpaperSettings extends StatelessWidget {
  const WallpaperSettings(this.app, this.row, {super.key});
  final AppModel app;
  final Widget Function(String title, Widget control) row;

  static const _steps = 39;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context), w = app.wallpaper;
    const range = Wallpaper.maxScale - Wallpaper.minScale;
    return Column(
      children: [
        row(
          'Pattern',
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              for (final pattern in Pattern.values)
                if (pattern != Pattern.picture) _sample(p, pattern),
            ],
          ),
        ),
        row(
          'Own Picture',
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (w.image case final image?) ...[_thumbnail(p, image), const SizedBox(width: 6)],
              TextButton(
                w.image == null ? 'Choose…' : 'Change…',
                onTap: () => unawaited(app.chooseWallpaper()),
              ),
              if (w.image != null)
                IconButton(
                  Glyph.close,
                  label: 'Remove the picture',
                  size: const Size(24, 24),
                  iconSize: 9,
                  onTap: () => unawaited(app.removeWallpaper()),
                ),
            ],
          ),
        ),
        if (w.isOn) ...[
          row(
            'Show Wallpaper In',
            Segments(
              values: const [false, true],
              value: w.isEverywhere,
              label: (all) => all ? 'Everywhere' : 'Gallery Only',
              onPick: (all) => app.setWallpaper((w) => w.isEverywhere = all),
            ),
          ),
          if (!w.isPicture)
            row(
              'Pattern Size',
              Segments(
                values: const [0, 1, 2],
                value: w.size,
                label: (s) => const ['Tiny', 'Medium', 'Large'][s],
                onPick: (s) => app.setWallpaper((w) => w.size = s),
              ),
            ),
          if (w.isPicture) ...[
            row(
              'Repeat Picture',
              Switch(
                isOn: w.isTiled,
                label: 'Repeat Picture',
                onTap: () => app.setWallpaper((w) => w.isTiled = !w.isTiled),
              ),
            ),
            if (w.isTiled)
              row(
                'Picture Size',
                PageSlider(
                  label: 'Picture size',
                  width: 240,
                  count: _steps,
                  page: ((w.scale - Wallpaper.minScale) / range * (_steps - 1)).round(),
                  onDrag: (step) => app.setWallpaper(
                    (w) => w.scale = Wallpaper.minScale + range * step / (_steps - 1),
                    isKept: false,
                  ),
                  onDone: () => app.setWallpaper((_) {}),
                ),
              ),
          ],
        ],
      ],
    );
  }

  /// The picture that was added. A click puts it up again after a pattern.
  Widget _thumbnail(Palette p, ui.Image image) {
    final isChosen = app.wallpaper.pattern == Pattern.picture;
    return Semantics(
      button: true,
      selected: isChosen,
      label: Pattern.picture.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => app.setWallpaper((w) => w.pattern = Pattern.picture),
        child: Container(
          width: 46,
          height: 28,
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(Sizes.radius),
            border: Border.all(color: isChosen ? p.accent : p.divider, width: isChosen ? 2 : 1),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: RawImage(image: image, fit: BoxFit.cover),
          ),
        ),
      ),
    );
  }

  Widget _sample(Palette p, Pattern pattern) {
    final isChosen = app.wallpaper.pattern == pattern;
    return Padding(
      padding: const EdgeInsets.only(left: 6),
      child: Semantics(
        button: true,
        selected: isChosen,
        label: pattern.label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => app.setWallpaper((w) => w.pattern = pattern),
          child: Container(
            width: 28,
            height: 28,
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: isChosen ? p.accent : p.divider, width: isChosen ? 2 : 1),
            ),
            child: ClipOval(
              child: CustomPaint(
                size: Size.infinite,
                painter: _Sample(pattern, p.ink),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Sample extends CustomPainter {
  _Sample(this.pattern, this.ink);
  final Pattern pattern;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    if (pattern == Pattern.none) return;
    final tile = pattern.tile;
    // Around the middle, so that the round sample holds four of the shapes.
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(.55);
    for (var y = -2; y < 2; y++) {
      for (var x = -2; x < 2; x++) {
        canvas.save();
        canvas.translate(x * tile.width, y * tile.height);
        pattern.draw(canvas, ink);
        canvas.restore();
      }
    }
  }

  @override
  bool shouldRepaint(_Sample old) => true;
}
