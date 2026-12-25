part of '../flow_reader.dart';

/// A chapter that is ready to be shown.
class FlowPart {
  FlowPart(this.index, this.content);
  final int index;
  final rust.Chapter content;
  FlowLayout? layout;

  /// Where its long page begins in the view, when the book is scrolled.
  double top = 0;
  double get bottom => top + layout!.height;

  /// Pictures around what is on screen, scaled for it.
  final pictures = <String, ui.Image>{};
  final _wanted = <String>{};

  void drop(String src) {
    pictures.remove(src)?.dispose();
    _wanted.removeWhere((w) => w.startsWith('$src '));
  }

  void dispose() {
    layout?.dispose();
    for (final i in pictures.values) {
      i.dispose();
    }
    pictures.clear();
  }
}

/// A page on screen and where it is in the view.
typedef ShownPage = ({FlowPart part, int page, Offset at});

/// A place between letters in one of the chapters.
typedef BookSpot = ({int chapter, FlowSpot spot});
