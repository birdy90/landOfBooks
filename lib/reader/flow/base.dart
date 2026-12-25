part of '../flow_reader.dart';

/// What every part of the reader works with: the chapters that are set, the view they
/// are set for, and what is selected in them.
abstract class _FlowBase extends Reader {
  _FlowBase(
    super.place,
    super.look,
    this._book,
    this._chapters,
    this._toc,
    this._options,
    this._isCyrillic,
    this._counts,
    this._fonts,
  );

  final FlowBook _book;
  final int _chapters;
  final List<TocItem> _toc;
  final CountStore _counts;

  /// Before the names of the book's fonts, which are loaded for the whole app.
  final String _fonts;
  ReadingOptions _options;
  Uint32List? _weights;

  /// Picks the place to start at, once there is a layout to look in.
  int Function(FlowLayout layout)? _arriving;

  /// Chapters that are set, in order. Only one when there are pages.
  List<FlowPart> _parts = const [];

  /// The one with [place].
  FlowPart? _part;
  int get chapter => _part?.index ?? place.chapter;
  FlowLayout? get layout => _part?.layout;
  bool _isCyrillic;

  /// The page of the chapter with [place]. [sheet] shows it with its neighbor.
  int page = 0;
  WordHit? hit;
  bool _isLoading = false;

  @override
  bool get isFlow => true;

  bool get _isCoverAlone => look.coverAlone && chapter == 0;

  /// Columns on screen, even if the last ones are empty.
  int columns = 1;
  bool get isDouble => columns > 1;

  double _snap(double v) => (v * _ratio).roundToDouble() / _ratio;

  int _request = 0;

  void _keep(List<FlowPart> parts) {
    _epoch++;
    for (final p in _parts) {
      if (!parts.contains(p)) p.dispose();
    }
    _parts = parts;
  }

  

  double get fontSize => _normalSize * look.zoom;

  Size _view = Size.zero;
  Palette _palette = Palette.light;
  double _ratio = 1;
  double _gutter = 0;

  /// The left edge of scrolled text.
  double _left = 0;

  /// The style of one page. Scrolled text differs only in having no pages.
  late FlowStyle _pageStyle;

  // Scrolling

  /// How far the window is below the line of [place] when the text is scrolled: a part
  /// of a line, of a tall picture or of the space between chapters.
  double _shift = 0;

  /// The position in the chapter that the saved place opens at.
  int get _savedOffset => place.offset;

  /// Changes when chapters go away or are set again, so that late ones are not added.
  int _epoch = 0;

  @override
  OpenNote? note;

  /// The page [hit] is on.
  (int chapter, int page)? _hitPage;

  BookSpot? _from;
  BookSpot? _to;

  /// Both ends in reading order, or null when nothing is selected.
  (BookSpot, BookSpot)? get _selection {
    final a = _from, b = _to;
    if (a == null || b == null || a == b) return null;
    final order = a.chapter != b.chapter ? a.chapter - b.chapter : compareSpots(a.spot, b.spot);
    return order < 0 ? (a, b) : (b, a);
  }

  /// The selected part of a chapter.
  (FlowSpot, FlowSpot)? _selectedIn(int chapter) {
    final ends = _selection;
    if (ends == null) return null;
    final (a, b) = ends;
    if (chapter < a.chapter || chapter > b.chapter) return null;
    return (
      chapter == a.chapter ? a.spot : (block: 0, offset: 0),
      chapter == b.chapter ? b.spot : (block: 1 << 40, offset: 0),
    );
  }

  void _clear() {
    hit = null;
    _from = _to = null;
    note = null;
  }

  // What one part asks of a later one.

  void _arrange();
  void _loadPictures();
  Future<void> _jumpTo(int chapter, int Function(FlowLayout layout) find);
  Future<rust.Chapter> _read(int index, ReadingOptions options);
  void _stack();
  void _fill();
}

final _cyrillic = RegExp('[\u0400-\u04FF]');

/// The text size at 100%.
const _normalSize = 18.0;

/// Above the first line of a page.
const _top = 20.0;

/// Between two chapters of scrolled text, and below the last one.
const _between = 72.0, _bottom = 48.0;

/// Tells which saved place a kept shift of scrolled text belongs to.
double _spotKey(Place at) => at.chapter * 4294967296.0 + at.offset;
