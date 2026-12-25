part of '../app_model.dart';

/// Where each book was left.
mixin _Progress on _Model {
  final _unsaved = <Entry>{};
  Future<void>? _saving;

  @override
  void _moved(Entry entry, Place place, double progress) {
    entry
      ..place = place
      ..progress = progress;
    _unsaved.add(entry);
    _saving ??= _save();
  }

  /// Runs on a Rust thread. Turning pages faster than the disk writes keeps only the
  /// latest place of each book.
  Future<void> _save() async {
    while (_unsaved.isNotEmpty) {
      final e = _unsaved.first;
      _unsaved.remove(e);
      try {
        await _db.setPosition(
          id: e.id,
          chapter: e.place.chapter,
          offset: e.place.offset,
          progress: e.progress,
        );
      } catch (error) {
        debugPrint('place not saved: $error');
      }
    }
    _saving = null;
  }

  /// The place stays. Reading on counts the progress from it again.
  void markAsRead(Entry entry) {
    _moved(entry, entry.place, 1);
    notifyListeners();
  }

  /// As a book opened and closed at once: among the started ones, with next to nothing
  /// read. The place stays, and reading counts the progress from it again.
  void markAsStarted(Entry entry) {
    _moved(entry, entry.place, .001);
    notifyListeners();
  }

  /// As a book not yet opened: at its start, with no way back to other places.
  Future<void> resetProgress(Entry entry) async {
    var isOpen = false;
    for (final tab in [...tabs.where((t) => t.entry == entry)]) {
      if (tab.own != null) tab.own = (chapter: 0, offset: 0);
      final reader = tab.reader;
      // An open book moves first, because every move saves a progress of its own.
      await reader?.rewind();
      if (reader != null && !reader.isGone) {
        reader.forgetJumps();
        if (tab.own == null) isOpen = true;
      }
    }
    if (!isOpen) {
      entry.jumps = [];
      unawaited(_db.setJumps(id: entry.id, jumps: ''));
    }
    _moved(entry, (chapter: 0, offset: 0), 0);
    notifyListeners();
    _saveTabs();
  }
}
