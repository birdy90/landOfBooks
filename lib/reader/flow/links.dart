part of '../flow_reader.dart';

/// Links and notes of the book.
mixin _Links on _FlowBase, _Sheets, _Loading, _Selecting {
  @override
  void closeNote() {
    if (note == null) return;
    note = null;
    notifyListeners();
  }

  /// The link under a point and the chapter it is in.
  (rust.Run, int)? _linkAt(Offset at) {
    final under = _pageUnder(at);
    final run = under?.part.layout!.pages[under.page].linkAt(at - under.at);
    return run == null ? null : (run, under!.part.index);
  }

  @override
  void tap(Offset at) {
    final link = _linkAt(at);
    if (link == null) return;
    clearMark();
    unawaited(follow(link.$1, link.$2, at));
  }

  /// Shows a footnote, opens a web page, or goes to a place in the book. [from] is the
  /// chapter with the link, and [at] the click, if a note may be shown there.
  Future<void> follow(rust.Run run, int from, Offset? at) async {
    final href = run.href!;
    final target = _book.target(chapter: from, href: href);
    if (target.url case final url?) return Native.openLink(url);
    if (run.note && at != null) {
      final content = await _book.note(
        chapter: from,
        href: href,
        bookStyles: _options.bookStyles,
        hyphens: _options.hyphens,
      );
      if (content != null && !isGone) {
        await _loadFonts(content);
        final line = fontSize * _options.lineHeight;
        note = (
          at: Rect.fromCenter(center: at, width: 8, height: line),
          content: content,
          chapter: target.chapter ?? from,
          href: href,
        );
        notifyListeners();
        return;
      }
    }
    await jump(from, href);
  }

  /// Goes where a link leads. The way back is remembered.
  Future<void> jump(int from, String href) async {
    final target = _book.target(chapter: from, href: href);
    final to = target.chapter;
    if (to == null || isGone) return;
    note = null;
    await _jumpTo(to, (l) => l.startOf(target.fragment));
  }

  /// The look of a note: the page's text a little smaller.
  FlowStyle noteStyle(double width, double height) => FlowStyle(
    size: Size(width, height),
    palette: _palette,
    fontSize: math.max(fontSize * .85, 12),
    lineHeight: math.min(_options.lineHeight, 1.45),
    justify: _options.justify,
    typeface: _options.typeface,
    bookFonts: _fonts,
  );
}
