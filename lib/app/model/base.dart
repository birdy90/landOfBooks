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

  // What one part asks of a later one.

  Future<void> _openReader(BookTab tab);
  Future<void> checkFiles();
  Future<String?> _access(Entry entry);
  Future<bool> _find(Entry entry);
  void _closeAll(Entry entry);
  void _moved(Entry entry, Place place, double progress);
  void _saveTabs();
}
