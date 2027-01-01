part of '../flow_reader.dart';

/// The text of a PDF or DjVu book, set anew. Every page of the original is an anchor, so
/// that the place and the bookmarks are the same as with the pages shown as they are.
class ReflowReader extends FlowReader {
  ReflowReader._(
    super.place,
    super.look,
    super.book,
    super.chapters,
    super.toc,
    super.options,
    super.isCyrillic,
    super.counts,
    super.fonts,
  ) : super._();

  static const _anchor = 'page-';

  /// The page of the original that has a place of the current chapter.
  int get _original => _pageAt(place.offset);

  int _pageAt(int at) {
    var page = 0;
    var isFirst = true;
    for (final b in layout?.blocks ?? const []) {
      for (final a in b.block.anchors) {
        if (!a.startsWith(_anchor) || (b.start > at && !isFirst)) continue;
        page = int.parse(a.substring(_anchor.length));
        isFirst = false;
      }
      if (b.start > at && !isFirst) break;
    }
    return page;
  }

  @override
  Place get savedPlace => layout == null ? super.savedPlace : (chapter: _original, offset: 0);

  @override
  int get _savedOffset => layout!.startOf(_find(_original).fragment);

  @override
  bool get canNote => false;

  @override
  Mark? takeNote(Offset at, {Offset? from}) => null;

  Target _find(int page) => _book.target(chapter: 0, href: '$_anchor$page');

  @override
  Mark bookmarkHere() {
    final here = super.bookmarkHere();
    return Mark(
      id: 0,
      kind: here.kind,
      chapter: _original,
      offset: 0,
      end: 0,
      x: 0,
      y: 0,
      quote: here.quote,
      body: '',
    );
  }

  @override
  Mark? bookmarkSelection() {
    final here = super.bookmarkSelection();
    final ends = _selection;
    final l = layout;
    if (here == null || ends == null || l == null) return null;
    return Mark(
      id: 0,
      kind: here.kind,
      chapter: _pageAt(here.offset),
      offset: 0,
      end: 0,
      x: 0,
      y: 0,
      quote: here.quote,
      body: '',
    );
  }

  @override
  bool isOnScreen(Mark mark) {
    final to = _find(mark.chapter);
    final l = layout;
    if (l == null || to.chapter != chapter) return false;
    final offset = l.startOf(to.fragment);
    if (!isScroll) return sheet.contains(l.pageAt(offset));
    return offset >= place.offset && offset <= l.offsetAt(_view.height - _part!.top);
  }

  /// The page of the original, which is what a reader of both would look for.
  @override
  int? pageOfMark(Mark mark) => mark.chapter;

  @override
  void goToMark(Mark mark) {
    final to = _find(mark.chapter);
    if (to.chapter case final c?) unawaited(_jumpTo(c, (l) => l.startOf(to.fragment)));
  }

  @override
  Offset? bubbleOf(Mark note) => null;
}
