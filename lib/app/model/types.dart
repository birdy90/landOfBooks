part of '../app_model.dart';

/// What the sidebar next to a page shows.
enum SidePanel { contents, bookmarks, notes, search }

/// Something to be confirmed before it is done.
typedef Question = ({String title, String text, String action, VoidCallback run});

/// A name asked from the user.
typedef NamePrompt = ({String title, String initial, String action, ValueChanged<String> run});

/// A book of the gallery.
class Entry {
  Entry(this.book)
    : path = book.path,
      cover = book.cover,
      title = book.title,
      folder = book.folder,
      coverColor = book.coverColor,
      crop = book.crop,
      reflow = book.reflow,
      jumps = readJumps(book.jumps),
      place = (chapter: book.chapter, offset: book.offset),
      progress = book.progress,
      look = (
        zoom: book.zoom,
        spread: book.spread,
        coverAlone: book.coverAlone,
        scroll: book.scroll,
        pan: Offset(book.panX, book.panY),
      );

  /// As it was when read from the database. What changes is in the other fields.
  final Book book;
  String path;

  /// The group of the gallery; empty without one.
  String folder;

  /// 0: not made yet, 1: made, 2: the book has none, 3: a picture the user chose.
  Cover cover;
  String title;

  /// 0: the picture, or a color picked by the app. Otherwise one of [CoverColors], or
  /// [CoverColors.noPicture].
  int coverColor;

  /// PDF and DjVu: empty margins cut off, or the text set anew.
  bool crop;
  bool reflow;

  /// Grows with each new picture, so that it is read again.
  int coverVersion = 0;
  List<Jump> jumps;
  Place place;
  BookView look;
  double progress;
  bool isMissing = false;

  int get id => book.id;
  bool get isStarted => progress > 0;
  bool get isFinished => (progress * 100).round() >= 100;
  bool get hasPicture => cover == Cover.made || cover == Cover.chosen;
}

/// A book in the title bar. It is opened when the tab is first shown.
class BookTab {
  BookTab(this.entry);
  final Entry entry;

  /// On the right half of the window.
  bool isRight = false;

  /// Where a second view of a book stands. Null for the view whose place is the book's.
  Place? own;

  /// How a second view shows the book, once it differs from the book's.
  BookView? ownLook;

  Reader? reader;
  String? _path;
  String? error;

  /// The file wants a password.
  bool isLocked = false;

  /// The last password was not the right one.
  bool isRefused = false;

  /// Opened with a password. It is not kept, so the book cannot be closed and opened
  /// again without asking.
  bool _hasPassword = false;

  /// When another tab or the gallery took its place.
  DateTime _leftAt = DateTime.now();

  bool _isOpening = false;
  bool get isOpening => _isOpening;
}
