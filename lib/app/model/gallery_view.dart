part of '../app_model.dart';

/// How large the gallery is, and the books picked in it to be dealt with together.
mixin _GalleryView
    on _Model, _Settings, _Progress, _Tabs, _Marks, _Books, _Input, _Covers, _Library, _Folder, _Groups {
  /// Steps of the size of covers; 1 is the size they are made for.
  static const galleryScales = [.7, .85, 1.0, 1.2, 1.45, 1.75];

  double galleryScale = 1;

  /// One step up or down; 0 goes back to the usual size.
  void zoomGallery(int by) {
    final at = galleryScales.indexOf(galleryScale);
    final to = by == 0 || at < 0
        ? 1.0
        : galleryScales[(at + by).clamp(0, galleryScales.length - 1)];
    if (to == galleryScale) return;
    galleryScale = to;
    notifyListeners();
    _db.setSetting(key: 'galleryScale', value: '$to');
  }

  @override
  void run(String name) {
    final step = const {'zoomIn': 1, 'zoomOut': -1, 'zoomReset': 0}[name];
    // With no book on screen the commands are about the gallery.
    if (step != null && active == null) return zoomGallery(step);
    super.run(name);
  }

  final _picked = <int>{};

  /// A click on a book picks it and does not open it, as long as any book is picked.
  bool get isPicking => _picked.isNotEmpty;

  /// In the order they were picked in is where the next range starts.
  List<Entry> get picked => [
    for (final e in entries)
      if (_picked.contains(e.id)) e,
  ];

  bool isPicked(Entry entry) => _picked.contains(entry.id);

  void stopPicking() {
    _picked.clear();
    notifyListeners();
  }

  void togglePick(Entry entry) {
    if (!_picked.remove(entry.id)) _picked.add(entry.id);
    notifyListeners();
  }

  void pick(Iterable<Entry> books) {
    _picked.addAll([for (final e in books) e.id]);
    notifyListeners();
  }

  /// Picks all from the book picked last to [to], as they lie in [order].
  void pickRange(Entry to, List<Entry> order) {
    final from = order.indexWhere((e) => e.id == _picked.lastOrNull);
    final end = order.indexOf(to);
    if (from < 0 || end < 0) return pick([to]);
    pick(order.sublist(math.min(from, end), math.max(from, end) + 1));
    // The next range starts here.
    _picked
      ..remove(to.id)
      ..add(to.id);
  }

  /// Takes the picked books out of the gallery. Their files stay where they are.
  Future<void> removePicked() async {
    final books = picked;
    stopPicking();
    for (final e in books) {
      await remove(e);
    }
    if (books.length > 1) say('${books.length} books were removed. They are in Hidden & Missing.');
  }

  /// A book that is gone is not picked.
  @override
  Future<void> remove(Entry entry) {
    _picked.remove(entry.id);
    return super.remove(entry);
  }

  @override
  Future<void> forget(List<Entry> books) {
    _picked.removeAll([for (final e in books) e.id]);
    return super.forget(books);
  }

  /// What was picked is out of sight elsewhere, and must not be acted on there.
  @override
  void openShelf(String group) {
    _picked.clear();
    super.openShelf(group);
  }

  @override
  void setQuery(String to) {
    if (to != query) _picked.clear();
    super.setQuery(to);
  }

  @override
  bool _onEscape(KeyEvent e) {
    final isFree = !_isTyping && !isCovered && prompting == null && editing == null;
    if (e is KeyDownEvent &&
        e.logicalKey == LogicalKeyboardKey.escape &&
        isPicking &&
        active == null &&
        isFree) {
      stopPicking();
      return true;
    }
    return super._onEscape(e);
  }
}
