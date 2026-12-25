import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../reader/reader.dart';
import '../ui/controls.dart';
import 'app_model.dart';

/// A button by text that was just selected: keep it as a bookmark.
class SelectionOffer extends StatelessWidget {
  const SelectionOffer(this.app, this.reader, {super.key});
  final AppModel app;
  final Reader reader;

  static const _width = 132.0, _height = 34.0;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([reader, reader.offersBookmark]),
    builder: (context, _) => LayoutBuilder(
      builder: (context, box) {
        final area = reader.offersBookmark.value ? reader.selectionArea : null;
        if (area == null || area.bottom < 0 || area.top > box.maxHeight) {
          return const SizedBox.shrink();
        }
        // Above the first line, or below it at the top of the window.
        final top = area.top - _height - 6 >= 4 ? area.top - _height - 6 : area.bottom + 6;
        return Stack(
          children: [
            Positioned(
              left: area.left.clamp(4, math.max(4, box.maxWidth - _width - 4)),
              top: top,
              child: Appear(
                child: Floating(
                  padding: const EdgeInsets.all(2),
                  child: TextButton(
                    'Add Bookmark',
                    onTap: () => unawaited(app.bookmarkSelection()),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}
