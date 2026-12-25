part of '../app_model.dart';

/// What every part of the model works with.
abstract class _Model extends ChangeNotifier {
  _Model(this._db, this._folder, this.titleBar);

  final Library _db;
  final String _folder;
  String get folder => _folder;

  /// Newest first.
  List<Entry> entries = [];
  final List<BookTab> tabs = [];

  /// The tab that has the keyboard. Null while the gallery is shown.
  BookTab? active;

  final sides = Sides();

  /// One tab, or two when the window is split, from left to right.
  List<BookTab> get visible => sides.visible(tabs, active);
  ReadingOptions options = const ReadingOptions();

  TitleBarMetrics titleBar;

  bool isDropping = false;

  /// A short message over the window.
  String? notice;
  Timer? _noticeTimer;

  /// A missing book the user tried to open.
  Entry? lost;

  /// The book whose title and cover are being changed.
  Entry? editing;

  /// The note that is open for reading and writing.
  Mark? openNote;

  /// Removed from the gallery, but still known with all that was noted in them.
  final hidden = <Entry>[];
  bool isManaging = false;

  void say(String message) {
    notice = message;
    _noticeTimer?.cancel();
    _noticeTimer = Timer(const Duration(seconds: 5), () {
      notice = null;
      notifyListeners();
    });
    notifyListeners();
  }

  Question? question;

  void ask(Question q) {
    question = q;
    notifyListeners();
  }

  void answer(bool isYes) {
    final q = question;
    question = null;
    notifyListeners();
    if (isYes) q?.run();
  }

  void forgetLost() {
    lost = null;
    notifyListeners();
  }

  /// The search field of the sidebar.
  final findFocus = FocusNode();

  /// Whether that field takes the keyboard when it appears.
  bool searchTakesKeys = true;

  /// Has the keyboard when no text field does.
  final keys = FocusNode();

  final _typing = <Object>{};
  bool get _isTyping => _typing.isNotEmpty;

  /// Every group of the library, also the empty ones.
  final groups = <String>{};

  /// The group the gallery shows; empty at the top.
  String shelf = '';

  /// A name to be typed in.
  NamePrompt? prompting;

  void prompt(NamePrompt p) {
    prompting = p;
    notifyListeners();
  }

  void answerPrompt(String? name) {
    final p = prompting;
    prompting = null;
    notifyListeners();
    if (name != null) p?.run(name);
  }

  /// Files are being moved.
  bool isMovingFiles = false;

  /// Books whose files are being moved, which are not to be opened meanwhile.
  final _moving = <Entry>{};

  Future<void> _turn = Future.value();

  /// Runs [work] once all work given before it is done.
  Future<T> _inTurn<T>(Future<T> Function() work) {
    final result = _turn.then((_) => work());
    _turn = result.then((_) {}, onError: (_) {});
    return result;
  }

  // What one part asks of a later one.

  Future<void> scanFolder();
  Future<void> _placeNew(Entry entry, String into);
  Future<void> _matchDisk(List<String> books, List<String> groups);

  Future<void> _openReader(BookTab tab);
  Future<void> checkFiles();
  Future<String?> _access(Entry entry);
  Future<bool> _find(Entry entry);
  void _closeAll(Entry entry);
  void _moved(Entry entry, Place place, double progress);
  void _saveTabs();
}
