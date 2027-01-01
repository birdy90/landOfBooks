part of '../app_model.dart';

/// How the app looks and how books are read, as the user set it.
mixin _Settings on _Model {
  bool _isChoosing = false;

  /// One panel at a time, however often it is asked for.
  Future<List<PickedFile>> _choose({bool multiple = true, bool images = false}) async {
    if (_isChoosing) return const [];
    _isChoosing = true;
    try {
      return await Native.chooseFiles(multiple: multiple, images: images);
    } finally {
      _isChoosing = false;
    }
  }

  /// `system`, `light` or `dark`.
  String theme = 'system';

  /// Behind the text of EPUB and FB2 books.
  Paper textPaper = Paper.auto;

  /// Behind the pages of PDF and DjVu books. White, whatever the theme, until the user
  /// wants another one: pictures change with it.
  Paper pagePaper = Paper.white;

  Paper paperOf(Reader reader) => reader.isFlow ? textPaper : pagePaper;
  void setPaper({required bool isFlow, required Paper to}) {
    isFlow ? textPaper = to : pagePaper = to;
    notifyListeners();
    _db.setSetting(key: isFlow ? 'textPaper' : 'pagePaper', value: to.name);
  }

  /// The line under the pages of a book, with their numbers.
  bool showsStatus = true;

  void setShowsStatus(bool to) {
    showsStatus = to;
    notifyListeners();
    _db.setSetting(key: 'showStatus', value: to ? '1' : '0');
  }

  /// Closing the tab on screen goes to the gallery, not to the tab next to it.
  bool closesToGallery = false;

  void setClosesToGallery(bool to) {
    closesToGallery = to;
    notifyListeners();
    _db.setSetting(key: 'closeToGallery', value: to ? '1' : '0');
  }

  /// A drag with the mouse moves a zoomed or scrolled page. Off until asked for.
  bool dragsPages = false;

  void setDragsPages(bool to) {
    dragsPages = to;
    notifyListeners();
    _db.setSetting(key: 'dragPages', value: to ? '1' : '0');
  }

  /// The gallery shows books by title, not the last opened first.
  bool sortByTitle = false;

  void setSortByTitle(bool to) {
    sortByTitle = to;
    notifyListeners();
    _db.setSetting(key: 'sort', value: to ? 'title' : 'recent');
  }

  /// Whether covers carry the type of the file.
  bool showsFormat = true;

  void setShowsFormat(bool to) {
    showsFormat = to;
    notifyListeners();
    _db.setSetting(key: 'showsFormat', value: to ? '1' : '0');
  }

  /// Between the pages of books of pages; null until the user picks one.
  int? pageGap;

  void setPageGap(int to) {
    pageGap = to;
    for (final t in tabs) {
      if (t.reader case final PagedReader r) r.chosenGap = to;
    }
    notifyListeners();
    _db.setSetting(key: 'pageGap', value: '$to');
  }

  /// The search field of the gallery.
  final searchFocus = FocusNode();

  /// What the gallery is narrowed to.
  String query = '';

  void setQuery(String to) {
    query = to;
    notifyListeners();
  }

  /// How the gallery groups books.
  bool startedFirst = true;
  bool finishedLast = true;

  /// The top of the gallery shows the started books of all groups, not only its own.
  bool startedFromAll = false;

  void setStartedFromAll(bool to) {
    startedFromAll = to;
    notifyListeners();
    _db.setSetting(key: 'startedFromAll', value: to ? '1' : '0');
  }

  void setGrouping({bool? started, bool? finished}) {
    startedFirst = started ?? startedFirst;
    finishedLast = finished ?? finishedLast;
    notifyListeners();
    _db.setSetting(key: 'startedFirst', value: startedFirst ? '1' : '0');
    _db.setSetting(key: 'finishedLast', value: finishedLast ? '1' : '0');
  }

  void setTheme(String to) {
    theme = to;
    notifyListeners();
    Native.setAppearance(to);
    _db.setSetting(key: 'theme', value: to);
  }

  void setOptions(ReadingOptions to) {
    options = to;
    for (final t in tabs) {
      if (t.reader case final FlowReader r) r.setOptions(to);
    }
    notifyListeners();
    to.toSettings().forEach((key, value) => _db.setSetting(key: key, value: value));
  }

  // The wallpaper

  final wallpaper = Wallpaper();
  String get _wallpaperPath => '$_folder/wallpaper/${wallpaper.file}';

  /// [isKept] is false while a slider moves.
  void setWallpaper(void Function(Wallpaper) change, {bool isKept = true}) {
    change(wallpaper);
    notifyListeners();
    if (!isKept) return;
    for (final MapEntry(:key, :value) in wallpaper.toSettings().entries) {
      _db.setSetting(key: key, value: value);
    }
  }

  /// Forgets the user's picture and deletes the copy of it.
  Future<void> removeWallpaper() async {
    if (wallpaper.file.isEmpty) return;
    final copy = File(_wallpaperPath);
    wallpaper.image = null;
    setWallpaper((w) {
      w.file = '';
      if (w.pattern == Pattern.picture) w.pattern = Pattern.none;
    });
    if (copy.existsSync()) await copy.delete();
  }

  Future<void> chooseWallpaper() async {
    final picked = (await _choose(multiple: false, images: true)).firstOrNull;
    if (picked != null) await useWallpaper(picked.path);
  }

  /// Keeps a copy of the picture, so that the original may move or go.
  Future<void> useWallpaper(String path) async {
    final dot = path.lastIndexOf('.');
    // A new name each time, so that nothing shows the picture before.
    final name = '${DateTime.now().millisecondsSinceEpoch}${dot < 0 ? '' : path.substring(dot)}';
    final before = wallpaper.file.isEmpty ? null : File(_wallpaperPath);
    final old = wallpaper.image;
    final copy = '$_folder/wallpaper/$name';
    try {
      await Directory('$_folder/wallpaper').create(recursive: true);
      await File(path).copy(copy);
      await wallpaper.load(copy);
    } on FileSystemException catch (e) {
      debugPrint('$e');
      return say('The picture could not be read');
    }
    if (wallpaper.image == null) {
      wallpaper.image = old;
      await File(copy).delete();
      return say('The picture could not be read');
    }
    setWallpaper(
      (w) => w
        ..file = name
        ..pattern = Pattern.picture,
    );
    if (before != null && before.existsSync()) await before.delete();
  }
}
