part of '../paged_reader.dart';

/// What every part of the reader works with: the pages, the view they are shown in, and
/// what is rendered and selected on them.
abstract class _PagedBase extends Reader {
  _PagedBase(super.place, super.look, this._book) : sizes = _book.sizes;

  final PageSource _book;
  final List<PageSize> sizes;

  int get page => place.chapter;
  double get zoom => look.zoom;

  /// The pages that belong on the screen now.

  /// Of most pages. The first one is often a cover of another shape.
  late final double _usualAspect =
      ([for (final s in sizes) s.width / s.height]..sort())[sizes.length ~/ 2];

  /// The pages that are there. They lag behind while the next ones render.
  List<int> visible = const [];
  final faces = <int, PageFace>{};
  final details = <int, PageDetail>{};
  final words = <int, List<Word>>{};
  final _links = <int, List<PageLink>>{};
  ({int page, Word word})? hit;

  Size _view = Size.zero;
  double ratio = 1;

  /// Top left corner of the sheet in the view.
  Offset _origin = Offset.zero;

  bool _isRendering = false;

  /// The user asked for pages as wide as the window, and has not zoomed since.
  bool _isFilling = false;

  /// The next sheet is reached from below, so it shows its end.
  bool _fromBelow = false;

  /// The corner a rectangle for a note is drawn from, and the rectangle so far.
  Offset? _drawFrom;
  Rect? _drawn;

  /// Pages that cannot be drawn.
  final _failed = <int>{};

  bool _isDone(int page) => faces.containsKey(page) || _failed.contains(page);
  bool isFailed(int page) => _failed.contains(page);

  /// Until the first pages are on screen.
  bool _isNew = true;
  Timer? _keeping;

  TextSpot? _from;
  TextSpot? _to;
  bool _isSelecting = false;

  // What one part asks of a later one.

  void _show();
  void _showStrip();
  Future<void> _sharpen();
  Offset _clamp(Offset o);
  void _unroll();
  void _keepSoon();
  void _jumpTo(int to);
  void goTo(int page, [int offset = 0]);
}

/// Space around the long strip of pages.
const _edge = 12.0;

/// Free space past the edges of a zoomed page.
const _safe = 32.0;

/// Keeps a page and how far down it the window is in one number.
const _spotStep = 1024.0;
