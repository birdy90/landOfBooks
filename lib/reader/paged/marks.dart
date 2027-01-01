part of '../paged_reader.dart';

/// Bookmarks and notes of the user.
mixin _Marking on _PagedBase, _Geometry, _Turning, _Selecting, _Searching {
  @override
  Mark bookmarkHere() => Mark(
    id: 0,
    kind: MarkKind.bookmark,
    chapter: page,
    offset: 0,
    end: 0,
    x: 0,
    y: 0,
    quote: (words[page] ?? const <Word>[]).take(12).map((w) => w.text).join(' '),
    body: '',
  );

  @override
  bool isOnScreen(Mark mark) => isScroll ? mark.chapter == page : sheet.contains(mark.chapter);

  @override
  int? pageOfMark(Mark mark) => mark.chapter;

  @override
  void goToMark(Mark mark) {
    final w = _book.window(mark.chapter);
    _reveal(mark.chapter, ((mark.y - w.top) / w.height).clamp(0, 1));
  }

  @override
  Offset? bubbleOf(Mark note) {
    for (final (page, box) in boxes) {
      if (page != note.chapter) continue;
      final w = _book.window(page);
      return box.topLeft +
          Offset(
            (note.x + note.width - w.left) / w.width * box.width,
            (note.y - w.top) / w.height * box.height,
          );
    }
    return null;
  }

  @override
  Rect? get selectionArea {
    for (final (page, box) in boxes) {
      if (selectionBoxes(page, box).firstOrNull case final first?) return first;
    }
    return null;
  }

  @override
  Mark? bookmarkSelection() {
    final first = selection.firstOrNull;
    if (first == null) return null;
    final w = _book.window(first.page);
    return Mark(
      id: 0,
      kind: MarkKind.bookmark,
      chapter: first.page,
      offset: 0,
      end: 0,
      x: 0,
      y: w.top + first.word.top * w.height,
      quote: quoteOf(selectedText),
      body: '',
    );
  }

  @override
  Rect? areaOf(Mark note) {
    if (note.width <= 0 || note.height <= 0) return null;
    for (final (page, box) in boxes) {
      if (page != note.chapter) continue;
      final w = _book.window(page);
      return Rect.fromLTWH(
        box.left + (note.x - w.left) / w.width * box.width,
        box.top + (note.y - w.top) / w.height * box.height,
        note.width / w.width * box.width,
        note.height / w.height * box.height,
      );
    }
    return null;
  }

  @override
  Mark? takeNote(Offset at, {Offset? from}) {
    final drawn = from != null && (at - from).distance >= 5 ? _onPage(from, at) : null;
    _drawFrom = null;
    _drawn = null;
    for (final (page, box) in boxes) {
      if (drawn == null ? !box.contains(at) : page != drawn.$1) continue;
      final area = drawn?.$2 ?? at & Size.zero;
      // As shares of the whole page, also when its margins are cut off.
      final w = _book.window(page);
      return Mark(
        id: 0,
        kind: MarkKind.note,
        chapter: page,
        offset: 0,
        end: 0,
        x: w.left + (area.left - box.left) / box.width * w.width,
        y: w.top + (area.top - box.top) / box.height * w.height,
        width: area.width / box.width * w.width,
        height: area.height / box.height * w.height,
        quote: '',
        body: '',
      );
    }
    return null;
  }
}
