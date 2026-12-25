part of '../flow_reader.dart';

/// Reading chapters and fonts, and showing a place.
mixin _Loading on _FlowBase, _Sheets, _Counting {
  @override
  Future<rust.Chapter> _read(int index, ReadingOptions options) async {
    final chapter = await _book.chapter(
      index: index,
      bookStyles: options.bookStyles,
      hyphens: options.hyphens,
    );
    await _loadFonts(chapter);
    return chapter;
  }

  Future<void> _loadFonts(rust.Chapter chapter) => FlowReader.loadFonts(_book, chapter.fonts, _fonts);

  /// Loads a chapter and shows [offset], or the place that [find] picks.
  Future<void> _load(
    int index, {
    int offset = 0,
    int Function(FlowLayout layout)? find,
    bool isMove = false,
    bool isNew = false,
  }) async {
    _lastMove.reset();
    stop();
    final ready = _parts.where((p) => p.index == index && p.layout != null).firstOrNull;
    if (ready != null && !isNew) {
      _go(ready, find == null ? offset : find(ready.layout!));
      return;
    }
    if (find != null || isMove) _shift = 0;
    _isLoading = true;
    note = null;
    final request = ++_request;
    try {
      final content = await _read(index, _options);
      if (isGone || request != _request) return;
      final part = FlowPart(index, content);
      // New options change the text, not the pictures.
      if (ready != null) {
        part.pictures.addAll(ready.pictures);
        part._wanted.addAll(ready._wanted);
        ready.pictures.clear();
      }
      _keep(const []);
      _parts = [part];
      _part = part;
      _checkScript(content);
      place = (chapter: index, offset: offset);
      if (!_view.isEmpty) {
        _arrange();
        if (find != null) _put(find(layout!));
        if (isMove) moved(place);
        _loadPictures();
      }
      notifyListeners();
    } finally {
      if (request == _request) _isLoading = false;
    }
  }

  /// Shows another place of a chapter that is loaded.
  void _go(FlowPart part, int offset) {
    if (part != _part) {
      _part = part;
      if (!isScroll) _keep([part]);
    }
    _clear();
    _shift = 0;
    _put(offset);
    moved(place);
    _loadPictures();
    notifyListeners();
  }

  /// Puts a position of the current chapter at the top.
  void _put(int offset) {
    if (isScroll) {
      place = (chapter: chapter, offset: offset);
      _part!.top = _top - layout!.topOf(offset);
      _stack();
      _fill();
    } else {
      page = layout!.pageAt(offset);
      place = (chapter: chapter, offset: layout!.pages[sheet.first].start);
    }
  }

  /// The column is measured for the book's alphabet: Cyrillic letters are wider. The
  /// title usually tells it; otherwise the first chapter with enough text does.
  void _checkScript(rust.Chapter content) {
    if (_isCyrillic) return;
    final letters = StringBuffer();
    for (final b in content.blocks) {
      for (final r in b.runs) {
        letters.write(r.text);
      }
      if (letters.length > 2000) break;
    }
    final text = letters.toString();
    final cyrillic = _cyrillic.allMatches(text).length;
    _isCyrillic = cyrillic * 3 > text.length;
  }

  /// Goes to another part of the book and remembers the way back.
  @override
  Future<void> _jumpTo(int chapter, int Function(FlowLayout layout) find) async {
    final from = (from: place, page: isCounted ? globalPage + 1 : null);
    await _load(chapter, find: find, isMove: true);
    if (!isGone && place != from.from) remember(from);
  }
}
