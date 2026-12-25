import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../ui/tokens.dart';

/// What lies behind the gallery, and around the pages if asked. The built-in ones are
/// drawn as lines in the ink of the paper, so they fit every color scheme. A picture of
/// the user is shown as it is.
enum Pattern {
  none('None'),
  dots('Dots'),
  grid('Grid'),
  lines('Lines'),
  crosses('Crosses'),
  waves('Waves'),
  hexagons('Hexagons'),
  picture('Own Picture');

  const Pattern(this.label);
  final String label;

  /// One tile at the medium size.
  Size get tile => switch (this) {
    waves => const Size(48, 20),
    hexagons => const Size(42, 24),
    crosses => const Size(28, 28),
    _ => const Size(22, 22),
  };

  /// Draws one tile. Shapes that cross an edge continue on the other side.
  void draw(Canvas canvas, Color ink) {
    final line = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final Size(width: w, height: h) = tile;
    switch (this) {
      case none || picture:
        break;
      case dots:
        canvas.drawCircle(Offset(w / 2, h / 2), 1.4, Paint()..color = ink);
      case grid:
        canvas.drawLine(Offset(0, .5), Offset(w, .5), line);
        canvas.drawLine(Offset(.5, 0), Offset(.5, h), line);
      case lines:
        for (final x in [-w, 0.0, w]) {
          canvas.drawLine(Offset(x, h), Offset(x + w, 0), line);
        }
      case crosses:
        final c = Offset(w / 2, h / 2);
        canvas.drawLine(c - const Offset(3.5, 0), c + const Offset(3.5, 0), line);
        canvas.drawLine(c - const Offset(0, 3.5), c + const Offset(0, 3.5), line);
      case waves:
        canvas.drawPath(
          Path()
            ..moveTo(0, h / 2)
            ..cubicTo(w * .17, h * .2, w * .33, h * .2, w / 2, h / 2)
            ..cubicTo(w * .67, h * .8, w * .83, h * .8, w, h / 2),
          line,
        );
      case hexagons:
        // Flat-topped cells, joined by the short lines between them.
        final side = w / 3;
        canvas.drawPath(
          Path()
            ..moveTo(0, h / 2)
            ..lineTo(side / 2, 0)
            ..lineTo(side * 1.5, 0)
            ..lineTo(side * 2, h / 2)
            ..lineTo(side * 1.5, h)
            ..lineTo(side / 2, h)
            ..close()
            ..moveTo(side * 2, h / 2)
            ..lineTo(w, h / 2),
          line,
        );
    }
  }
}

/// The choice of the user, and the picture itself once it is read.
class Wallpaper {
  Pattern pattern = Pattern.none;
  bool isEverywhere = false;

  /// Of a built-in pattern: 0 tiny, 1 medium, 2 large.
  int size = 1;

  /// The picture is repeated, else it is stretched over the whole window.
  bool isTiled = false;
  double scale = .5;
  static const minScale = .1, maxScale = 2.0;

  /// The file name of the picture in the app's own folder.
  String file = '';
  ui.Image? image;

  bool get isOn => pattern != Pattern.none && (pattern != Pattern.picture || image != null);
  bool get isPicture => pattern == Pattern.picture && image != null;

  void read(Map<String, String> s) {
    pattern = Pattern.values.asNameMap()[s['wallpaper']] ?? Pattern.none;
    isEverywhere = s['wallpaperAll'] == '1';
    size = (int.tryParse(s['wallpaperSize'] ?? '') ?? 1).clamp(0, 2);
    isTiled = s['wallpaperTile'] == '1';
    scale = (double.tryParse(s['wallpaperScale'] ?? '') ?? .5).clamp(minScale, maxScale);
    file = s['wallpaperFile'] ?? '';
  }

  Map<String, String> toSettings() => {
    'wallpaper': pattern.name,
    'wallpaperAll': isEverywhere ? '1' : '0',
    'wallpaperSize': '$size',
    'wallpaperTile': isTiled ? '1' : '0',
    'wallpaperScale': scale.toStringAsFixed(2),
    'wallpaperFile': file,
  };

  /// A large photograph is read smaller: more pixels than a screen has are of no use.
  Future<void> load(String path) async {
    const most = 3840;
    try {
      final buffer = await ui.ImmutableBuffer.fromUint8List(await File(path).readAsBytes());
      final codec = await ui.instantiateImageCodecWithSize(
        buffer,
        getTargetSize: (w, h) {
          final by = math.min(1.0, most / math.max(w, h));
          return ui.TargetImageSize(width: (w * by).round(), height: (h * by).round());
        },
      );
      image = (await codec.getNextFrame()).image;
      codec.dispose();
    } catch (e) {
      debugPrint('$path: $e');
      image = null;
    }
  }
}

/// Fills its room with the wallpaper, on top of whatever color is behind.
class WallpaperView extends StatelessWidget {
  const WallpaperView(this.wallpaper, {super.key});
  final Wallpaper wallpaper;

  @override
  Widget build(BuildContext context) {
    final w = wallpaper;
    final p = Palette.of(context);
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size.infinite,
          painter: _WallpaperPainter(
            w.pattern,
            w.isPicture ? w.image : null,
            p.ink.withValues(alpha: p.isDark ? .11 : .10),
            const [.6, 1.0, 1.9][w.size],
            w.isTiled,
            w.scale,
            MediaQuery.devicePixelRatioOf(context),
          ),
        ),
      ),
    );
  }
}

class _WallpaperPainter extends CustomPainter {
  _WallpaperPainter(
    this.pattern,
    this.image,
    this.ink,
    this.size,
    this.isTiled,
    this.scale,
    this.ratio,
  );
  final Pattern pattern;
  final ui.Image? image;
  final Color ink;
  final double size;
  final bool isTiled;
  final double scale;
  final double ratio;

  @override
  void paint(Canvas canvas, Size room) {
    final all = Offset.zero & room;
    canvas.clipRect(all);
    if (image case final image?) {
      if (isTiled) {
        _repeat(canvas, all, image, scale);
      } else {
        paintImage(
          canvas: canvas,
          rect: all,
          image: image,
          fit: BoxFit.cover,
          filterQuality: FilterQuality.medium,
        );
      }
      return;
    }
    if (pattern == Pattern.none || pattern == Pattern.picture) return;
    // One tile is drawn once, in the pixels of the screen, and then repeated.
    final tile = pattern.tile;
    final width = (tile.width * size * ratio).round(), height = (tile.height * size * ratio).round();
    final recorder = ui.PictureRecorder();
    pattern.draw(Canvas(recorder)..scale(width / tile.width, height / tile.height), ink);
    final picture = recorder.endRecording();
    final drawn = picture.toImageSync(width, height);
    picture.dispose();
    _repeat(canvas, all, drawn, 1 / ratio);
    drawn.dispose();
  }

  static void _repeat(Canvas canvas, Rect all, ui.Image image, double by) {
    final shader = ui.ImageShader(
      image,
      TileMode.repeated,
      TileMode.repeated,
      Matrix4.diagonal3Values(by, by, 1).storage,
      filterQuality: FilterQuality.medium,
    );
    canvas.drawRect(all, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(_WallpaperPainter old) =>
      old.pattern != pattern ||
      old.image != image ||
      old.ink != ink ||
      old.size != size ||
      old.isTiled != isTiled ||
      old.scale != scale ||
      old.ratio != ratio;
}
