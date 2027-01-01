part of '../app_model.dart';

/// The sidebar, bookmarks and notes.
mixin _Marks on _Model {
  /// What the sidebar shows, or null when there is none.
  SidePanel? panel;
  bool get hasContents => panel != null;

  void showPanel(SidePanel? to) {
    if (panel == to) return;
    searchTakesKeys = true;
    if (panel == SidePanel.search) active?.reader?.clearFound();
    panel = to;
    notifyListeners();
  }

  void openMark(Mark note) {
    openNote = note;
    notifyListeners();
  }

  void closeMark() {
    if (openNote == null) return;
    openNote = null;
    notifyListeners();
  }

  Future<void> toggleBookmark() async {
    final reader = active?.reader;
    if (reader == null) return;
    if (reader.hasSelection) return bookmarkSelection();
    if (reader.bookmarkOnScreen case final mark?) return removeMark(mark);
    await _addMark(reader.bookmarkHere());
  }

  Future<void> bookmarkSelection() async {
    final reader = active?.reader;
    final mark = reader?.bookmarkSelection();
    if (mark == null) return;
    reader!.offersBookmark.value = false;
    reader.clearMark();
    await _addMark(mark);
    say('Bookmark added');
  }

  Future<void> addNote(Mark note) async {
    active?.reader?.isNoting = false;
    final id = await _addMark(note);
    openNote = active?.reader?.marks.where((m) => m.id == id).firstOrNull;
    notifyListeners();
  }

  Future<int> _addMark(Mark mark) async {
    final tab = active!;
    final id = await _db.addMark(book: tab.entry.id, mark: mark);
    await _readMarks(tab.entry);
    return id.toInt();
  }

  /// A book can be on screen twice, and both show the same marks.
  Future<void> _readMarks(Entry entry) async {
    final marks = await _db.marks(book: entry.id);
    for (final t in tabs) {
      if (t.entry == entry) t.reader?.setMarks(marks);
    }
    notifyListeners();
  }

  Future<void> removeMark(Mark mark) async {
    final tab = active;
    if (openNote?.id == mark.id) openNote = null;
    await _db.removeMark(id: mark.id);
    if (tab != null) await _readMarks(tab.entry);
  }

  void setNoteText(Mark note, String body) {
    final tab = active;
    final reader = tab?.reader;
    if (tab == null || reader == null) return;
    final marks = [
      for (final m in reader.marks)
        if (m.id == note.id)
          Mark(
            id: m.id,
            kind: m.kind,
            chapter: m.chapter,
            offset: m.offset,
            end: m.end,
            x: m.x,
            y: m.y,
            width: m.width,
            height: m.height,
            quote: m.quote,
            body: body,
          )
        else
          m,
    ];
    for (final t in tabs) {
      if (t.entry == tab.entry) t.reader?.setMarks(marks);
    }
    unawaited(_db.setMarkBody(id: note.id, body: body));
  }
}
