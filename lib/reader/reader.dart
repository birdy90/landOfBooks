import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../core/native.dart';
import '../core/rust/api/books.dart' show FlowBook, findWords;
import '../core/rust/book.dart' show Chapter;
import '../core/rust/store.dart' show Book, Mark, MarkKind, Spread;
import '../ui/tokens.dart';
import 'fixed_pages.dart';
import 'flow_reader.dart';
import 'page_counter.dart';
import 'page_source.dart';
import 'cropped_pages.dart';
import 'paged_reader.dart';
import 'typefaces.dart';

export '../core/rust/store.dart' show MarkKind, Spread;

/// A place in a book. For PDF and DjVu [chapter] is the page, and [offset] is how much of
/// it is above the window when it is scrolled, in ten-thousandths.
typedef Place = ({int chapter, int offset});

/// [baseline] is where the word starts, in the window.
typedef FoundWord = ({String text, Offset baseline, double fontSize});

/// How one book is shown. [zoom] 1 is the whole page, or the normal text size.
/// [spread] is unset until something was chosen, and auto goes by the window's
/// width. With [scroll] the book
/// is one long page. [pan] is the spot of a zoomed page in the middle of the window, in
/// shares of the page. A scrolled book keeps there what [Place] is too coarse for, see
/// [Reader.keepSpot].
typedef BookView = ({double zoom, Spread spread, bool coverAlone, bool scroll, Offset pan});

extension BookViewCopy on BookView {
  BookView copyWith({double? zoom, Spread? spread, bool? coverAlone, bool? scroll, Offset? pan}) => (
    zoom: zoom ?? this.zoom,
    spread: spread ?? this.spread,
    coverAlone: coverAlone ?? this.coverAlone,
    scroll: scroll ?? this.scroll,
    pan: pan ?? this.pan,
  );
}

/// [at] is the link in the view. [content] belongs to [chapter].
typedef OpenNote = ({Rect at, Chapter content, int chapter, String href});

typedef Heading = ({String title, int depth});

/// A place the reader jumped from, and its page number then, if known.
typedef Jump = ({Place from, int? page});

/// As kept in the database: `chapter,offset,page;` with -1 for an unknown page.
String writeJumps(List<Jump> jumps) =>
    jumps.map((j) => '${j.from.chapter},${j.from.offset},${j.page ?? -1}').join(';');

List<Jump> readJumps(String text) => [
  for (final part in text.split(';'))
    if (part.split(',').map(int.tryParse).toList() case [final c?, final o?, final p?])
      (from: (chapter: c, offset: o), page: p < 0 ? null : p),
];

extension SpreadColumns on Spread {
  /// Null when the width of the window decides.
  int? get columns => switch (this) {
    Spread.one => 1,
    Spread.two => 2,
    Spread.unset || Spread.auto => null,
  };
}

/// Words found in a book. For books of pages [chapter] is the page and [areas] are the
/// places on it, in shares of the page; for text [offset] and [end] are in the chapter.
class SearchHit {
  SearchHit(
    String text,
    int from,
    int to, {
    required this.chapter,
    this.offset = 0,
    this.end = 0,
    this.areas = const [],
  }) : before = _oneLine(text.substring(math.max(from - 36, 0), from)),
       match = _oneLine(text.substring(from, to)),
       after = _oneLine(text.substring(to, math.min(to + 60, text.length)));

  final int chapter;
  final int offset;
  final int end;
  final List<Rect> areas;
  final String before;
  final String match;
  final String after;

  static String _oneLine(String s) => s.replaceAll(RegExp(r'\s+'), ' ');
}

/// What was found since the last step, and the share of the book that was looked through.
typedef SearchStep = ({List<SearchHit> hits, double done});

/// As texts are compared: without case, and with `ё` as `е`.
String foldText(String text) => text.toLowerCase().replaceAll('ё', 'е');

/// Where [wanted], or another form of its words, is in [text], as starts and ends.
Iterable<(int, int)> findAll(String text, String wanted) =>
    findWords(text: text, wanted: wanted).map((w) => (w.from, w.to));

/// Words as they are quoted in a mark.
String quoteOf(String text) {
  final quote = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  return quote.length > 300 ? '${quote.substring(0, 300)}…' : quote;
}

/// How flowing text is shown. The same for every book.
@immutable
class ReadingOptions {
  const ReadingOptions({
    this.bookStyles = true,
    this.hyphens = true,
    this.justify = false,
    this.typeface = Typeface.original,
    this.lineHeight = 1.5,
    this.margins = 1,
  });

  /// As saved in the database, by name.
  ReadingOptions.fromSettings(Map<String, String> s)
    : bookStyles = s['bookStyles'] != '0',
      hyphens = s['hyphens'] != '0',
      justify = s['justify'] == '1',
      typeface = Typeface.named(s['typeface']),
      lineHeight = (double.tryParse(s['lineHeight'] ?? '') ?? 1.5).clamp(minLine, maxLine),
      margins = (int.tryParse(s['margins'] ?? '') ?? 1).clamp(0, 2);

  Map<String, String> toSettings() => {
    'bookStyles': bookStyles ? '1' : '0',
    'hyphens': hyphens ? '1' : '0',
    'justify': justify ? '1' : '0',
    'typeface': typeface.name,
    'lineHeight': lineHeight.toStringAsFixed(1),
    'margins': '$margins',
  };

  static const minLine = 1.2, maxLine = 2.0;

  final bool bookStyles;
  final bool hyphens;

  /// Body text reaches both edges of the column.
  final bool justify;
  final Typeface typeface;
  final double lineHeight;

  /// 0 narrow, 1 normal, 2 wide.
  final int margins;

  ReadingOptions copyWith({
    bool? bookStyles,
    bool? hyphens,
    bool? justify,
    Typeface? typeface,
    double? lineHeight,
    int? margins,
  }) => ReadingOptions(
    bookStyles: bookStyles ?? this.bookStyles,
    hyphens: hyphens ?? this.hyphens,
    justify: justify ?? this.justify,
    typeface: typeface ?? this.typeface,
    lineHeight: lineHeight ?? this.lineHeight,
    margins: margins ?? this.margins,
  );
}

/// An open book and the place in it. Lives as long as its tab, while the view comes
/// and goes.
abstract class Reader extends ChangeNotifier {
  Reader(this.place, this.look);

  static Future<Reader> open(
    Book book,
    String path,
    Place place,
    BookView view,
    ReadingOptions options,
    CountStore counts, {
    String? password,
    bool crop = false,
    bool reflow = false,
  }) async {
    if (const ['pdf', 'djvu', 'cbz', 'cbr'].contains(book.format)) {
      if (reflow) {
        final content = await FlowBook.reflow(path: path, password: password);
        return FlowReader.open(book, content, place, view, options, counts, isReflow: true);
      }
      final PageSource pages = await FilePages.open(path, password);
      return PagedReader(crop ? await CroppedPages.of(pages) : pages, place, view);
    }
    final content = await FlowBook.open(path: path);
    final pages = await content.fixedPages();
    if (pages.isEmpty) return FlowReader.open(book, content, place, view, options, counts);
    final fonts = FlowReader.fontsOf(book);
    return PagedReader(
      FixedPages(content, pages, (all) => FlowReader.loadFonts(content, all, fonts), fonts),
      place,
      view,
    );
  }

  Timer? _keepingSpot;

  /// Remembers in [look] exactly where a scrolled book stands, once it has come to rest.
  @protected
  void keepSpot(Offset spot) {
    if (spot == look.pan) return;
    look = look.copyWith(pan: spot);
    _keepingSpot?.cancel();
    _keepingSpot = Timer(const Duration(milliseconds: 250), () => onLook?.call(look));
  }

  /// Changes only when the user moves through the book. A new layout never touches it,
  /// so switching options back and forth cannot drift.
  Place place;

  /// Called after every such move.
  void Function(Place place, double progress)? onMoved;

  BookView look;

  /// What an unset [BookView.spread] stands for in this kind of book.
  Spread get defaultSpread;

  /// Never unset.
  Spread get spread => look.spread == Spread.unset ? defaultSpread : look.spread;

  /// More than this would be a wall of small columns.
  static const maxColumns = 6;

  /// Called when [look] has changed.
  void Function(BookView look)? onLook;

  /// Completes with the first page ready to be painted.
  Future<void> get ready => _ready.future;
  final _ready = Completer<void>();

  @protected
  void setReady() {
    if (!_ready.isCompleted) _ready.complete();
  }

  /// Share of the book that has been read, 0 to 1.
  double get progress;
  String get status;

  /// Pages of the whole book, from 0. For text they depend on the setup, and are
  /// estimated until [isCounted].
  int get globalPage;
  int get pageCount;
  bool get isCounted => true;
  void goToPage(int page);

  /// Titles of the contents, read when first needed.
  Future<List<Heading>> get headings;

  /// The first page of a heading, or null when it leads nowhere.
  int? headingPage(int index);

  /// The heading being read, or -1.
  int get currentHeading;
  void goToHeading(int index);

  /// The first page alone only means something with two pages side by side.
  bool get isCoverAlone => look.coverAlone && spread == Spread.two;

  /// Changes how many pages are next to each other, or makes one long page of them.
  /// Asking for pages ends the scrolling.
  void setPages({Spread? spread, bool? coverAlone, bool? scroll}) {
    look = look.copyWith(
      spread: spread,
      coverAlone: coverAlone,
      scroll: scroll ?? (spread == null ? null : false),
    );
    stop();
    onLook?.call(look);
    onPagesChanged();
    notifyListeners();
  }

  @protected
  void onPagesChanged();

  /// The size as shown between the zoom buttons.
  String get zoomLabel => '${(look.zoom * 100).round()}%';
  bool get isFlow;
  void turn(int delta);

  /// A turn by a movement up or down, which reads on from where it leaves off.
  void turnVertically(int delta) => turn(delta);

  /// A pinch, or the wheel with Command. [at] is in the view and stays in place.
  void zoomBy(double factor, Offset at);

  /// One step in or out, or back to normal with 0.
  void zoomStep(int direction);

  /// Sets [BookView.zoom] as close to [to] as it goes.
  void zoomTo(double to);

  /// Text and pages move only when the user has asked for it.
  bool get isScroll => look.scroll;

  /// What is left of a movement that a key began.
  double _way = 0;
  Duration _lastTick = Duration.zero;
  late final _mover = Ticker(_onTick);

  /// Scrolls down, or up when negative, and slows down at the end.
  void slide(double distance) {
    if (!isScroll) return;
    if (Motion.isReduced) {
      panBy(Offset(0, -distance));
      return;
    }
    _way = distance.sign == _way.sign ? _way + distance : distance;
    if (_mover.isActive) return;
    _lastTick = Duration.zero;
    _mover.start();
  }

  void _onTick(Duration now) {
    final seconds = (now - _lastTick).inMicroseconds / 1e6;
    _lastTick = now;
    if (seconds == 0) return;
    final step = _way.abs() < 1 ? _way : _way * (1 - math.exp(-14 * seconds));
    _way -= step;
    if (!panBy(Offset(0, -step)) || _way == 0) stop();
  }

  /// Ends a movement.
  void stop() {
    _way = 0;
    if (_mover.isActive) _mover.stop();
  }

  /// Moves the page under the view. False if there is nowhere to go.
  bool panBy(Offset delta) => false;

  /// The mouse goes down at a place in the view and drags. With [canMove] a drag that
  /// does not begin on text takes the page along, where there is somewhere to go.
  void dragStart(Offset at, {bool canMove = false}) {}
  void dragTo(Offset at, Offset delta) {}

  /// Selects the paragraph under a point of the view.
  void selectParagraph(Offset at) {}

  /// A click at a place in the view.
  void tap(Offset at) {}

  // Jumps

  static const _maxJumps = 10;

  /// Places jumped from by a link, the contents or the page slider. Turning pages adds
  /// none.
  final jumps = <Jump>[];

  /// Called when [jumps] has changed.
  void Function(List<Jump> jumps)? onJumps;

  /// Pages turned and distance scrolled since the last jump.
  int _turns = 0;
  double _strolled = 0;

  @protected
  void remember(Jump jump) {
    jumps.add(jump);
    if (jumps.length > _maxJumps) jumps.removeAt(0);
    _turns = 0;
    _strolled = 0;
    onJumps?.call(jumps);
    notifyListeners();
  }

  void forgetJumps() {
    jumps.clear();
    onJumps?.call(jumps);
    notifyListeners();
  }

  /// Goes to the start of the book, with no way back.
  Future<void> rewind();

  @protected
  void turned() => _turns++;

  /// [height] is of the view.
  @protected
  void scrolled(double distance, double height) {
    _strolled += distance.abs();
    if (_strolled > height * 4) _turns = 99;
  }

  /// The way back, as a label. Null when there is none, or the reader has read on since;
  /// the menu command stays.
  String? get backLabel {
    if (jumps.isEmpty || _turns > 4) return null;
    final page = jumps.last.page;
    return page == null ? 'Back' : 'Back to page $page';
  }

  void goBack() {
    if (jumps.isEmpty) return;
    final jump = jumps.removeLast();
    _turns = 0;
    _strolled = 0;
    onJumps?.call(jumps);
    backTo(jump.from);
    notifyListeners();
  }

  @protected
  void backTo(Place to);

  /// A point of the window in the coordinates of the view, which [pageKey] marks.
  Offset toView(Offset global) =>
      (pageKey.currentContext?.findRenderObject() as RenderBox?)?.globalToLocal(global) ?? global;

  final pageKey = GlobalKey();

  /// Whether the page is what lies at a point of the window. Gestures that come from
  /// AppKit know nothing of what is drawn over it: panels, bars, notes and sheets.
  bool isPageAt(Offset global) {
    final context = pageKey.currentContext;
    if (context == null) return false;
    final hit = HitTestResult();
    WidgetsBinding.instance.hitTestInView(hit, global, View.of(context).viewId);
    final page = context.findRenderObject();
    return hit.path.any((entry) => entry.target == page);
  }

  // Search

  static const maxHits = 500;

  /// Goes through the whole book. Ends when the listener does.
  Stream<SearchStep> search(String wanted);

  /// Goes to a hit and marks it.
  void showHit(SearchHit hit);

  /// Takes the mark of a hit away.
  void clearFound();

  // Bookmarks and notes

  /// Of this book, in reading order.
  List<Mark> marks = const [];

  void setMarks(List<Mark> to) {
    marks = to;
    notifyListeners();
  }

  /// A bookmark for what is on screen, not saved yet.
  Mark bookmarkHere();

  bool isOnScreen(Mark mark);

  Mark? get bookmarkOnScreen =>
      marks.where((m) => m.kind == MarkKind.bookmark && isOnScreen(m)).firstOrNull;

  /// From 0, when it is known.
  int? pageOfMark(Mark mark);

  void goToMark(Mark mark);

  /// Where the sign of a note is in the view, when its place is on screen.
  Offset? bubbleOf(Mark note);

  /// The next click or selection makes a note.
  bool get isNoting => _isNoting;
  bool _isNoting = false;

  set isNoting(bool to) {
    if (to == _isNoting) return;
    _isNoting = to;
    clearMark();
    notifyListeners();
  }

  /// A note for a click at [at] in the view, or for the selection. A drag [from]
  /// another point makes it about the rectangle between them, where pages can have
  /// that. Not saved yet.
  Mark? takeNote(Offset at, {Offset? from});

  /// The rectangle being drawn for a note, in the view.
  Rect? get drawnArea => null;

  /// Where the rectangle of a note is in the view, when its place is on screen.
  Rect? areaOf(Mark note) => null;

  /// Lets go of what is only needed while the book is on screen.
  void relax() {}

  /// A footnote shown over the page.
  OpenNote? get note => null;
  void closeNote() {}

  bool get hasSelection => false;

  /// Selected text, or the marked word. Empty when there is none.
  String get selectedText => '';

  /// The first line of the selection in the view.
  Rect? get selectionArea => null;

  /// A bookmark at the selected text, which it quotes.
  Mark? bookmarkSelection() => null;

  /// The pointer has finished selecting, so that something can be offered for it.
  final offersBookmark = ValueNotifier(false);

  /// The word at a position in the window. Marks it on the page.
  FoundWord? markWord(Offset global);

  /// Takes the mark away.
  void clearMark();

  /// Shows the definition of the word at a position in the window.
  Future<String?> lookUp(Offset global) async {
    final word = markWord(global);
    if (word == null) return null;
    await Native.showDefinition(word.text, word.baseline, word.fontSize);
    return word.text;
  }

  /// The word without the punctuation and soft hyphens around and inside it.
  @protected
  static String bareWord(String text) => text
      .replaceAll('\u00AD', '')
      .replaceAll(RegExp(r'^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$', unicode: true), '');

  /// [palette] is for the paper the user has chosen. [tint] gives its colors to pages that
  /// come as pictures.
  Widget view(Palette palette, {ColorFilter? tint, bool onWallpaper = false});

  /// [place] as it is stored. It stays good when the book is opened in another way.
  @protected
  Place get savedPlace => place;

  /// Reflowed pages have no spots to pin a note to.
  bool get canNote => true;

  @protected
  void moved(Place to) {
    place = to;
    onMoved?.call(savedPlace, progress);
  }

  bool _isGone = false;
  bool get isGone => _isGone;

  @override
  void dispose() {
    _isGone = true;
    if (_keepingSpot?.isActive ?? false) {
      _keepingSpot!.cancel();
      onLook?.call(look);
    }
    _mover.dispose();
    offersBookmark.dispose();
    super.dispose();
  }
}
